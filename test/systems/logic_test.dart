import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/core/util/redact.dart';
import 'package:komodo_hub/systems/console/des.dart';
import 'package:komodo_hub/systems/console/rfb.dart';
import 'package:komodo_hub/systems/console/screen_keys.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/forms/api_schema.dart';
import 'package:komodo_hub/systems/forms/field_spec.dart';
import 'package:komodo_hub/systems/forms/form_model.dart';
import 'package:komodo_hub/systems/portainer/access.dart';
import 'package:komodo_hub/systems/portainer/add_environment_screen.dart';
import 'package:komodo_hub/systems/portainer/console.dart';
import 'package:komodo_hub/systems/portainer/container_form.dart';
import 'package:komodo_hub/systems/portainer/kube/app_form.dart';
import 'package:komodo_hub/systems/portainer/kube/kube.dart';
import 'package:komodo_hub/systems/portainer/kube/yaml.dart';
import 'package:komodo_hub/systems/portainer/logs.dart';
import 'package:komodo_hub/systems/portainer/models.dart';
import 'package:komodo_hub/systems/portainer/networks.dart';
import 'package:komodo_hub/systems/portainer/portainer_api.dart';
import 'package:komodo_hub/systems/portainer/service_form.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/proxmox/termproxy.dart';
import 'package:komodo_hub/systems/registry.dart';

import '../support/fake_system.dart';

Uint8List _hex(String s) =>
    Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

/// The parts of the other systems that only compute.
void main() {
  group('the description a Proxmox server gives of itself', () {
    final schema = ApiSchema.parse('''
const apiSchema = [ { "path": "/nodes", "info": {}, "children": [ {
  "path": "/nodes/{node}/lxc", "text": "lxc",
  "info": { "POST": { "method": "POST", "description": "Create a container.",
    "parameters": { "properties": {
      "node": {"type": "string"},
      "vmid": {"type": "integer", "minimum": 100},
      "hostname": {"type": "string", "optional": 1, "maxLength": 255},
      "onboot": {"type": "boolean", "optional": 1, "default": 0},
      "password": {"type": "string", "optional": 1},
      "net[n]": {"type": "string", "optional": 1, "format": {
        "name": {"type": "string"}, "bridge": {"type": "string", "optional": 1}}},
      "ostype": {"type": "string", "optional": 1, "enum": ["debian", "alpine"]}
  }}}}, "children": [] } ] } ]
;
Ext.onReady(function() {});''');

    test('becomes fields', () {
      final m = schema.method('POST', '/nodes/{node}/lxc')!;
      FieldSpec f(String n) => m.fields.firstWhere((f) => f.name == n);
      expect(m.pathNames, contains('node'));
      expect((f('vmid').kind, f('vmid').optional, f('vmid').min), (FieldKind.integer, false, 100));
      expect(f('onboot').kind, FieldKind.boolean);
      expect(f('ostype').options, ['debian', 'alpine']);
      expect(f('password').secret, isTrue);
      expect(f('net[n]').indexed, isTrue);
      expect([for (final p in f('net[n]').parts) p.name], ['name', 'bridge']);
      final again = ApiSchema.fromCache(jsonDecode(jsonEncode(schema.toCache())));
      expect(again.method('POST', '/nodes/{node}/lxc')!.fields.length, m.fields.length);
    });

    test('something else is refused', () {
      expect(() => ApiSchema.parse('<html>'), throwsFormatException);
      expect(() => ApiSchema.parse('x = [ {"path": '), throwsFormatException);
    });
  });

  group('forms', () {
    const fields = [
      FieldSpec('name', optional: false),
      FieldSpec('memory', kind: FieldKind.integer, min: 16),
      FieldSpec('net[n]'),
    ];

    test('only what changed is sent, and what was emptied is named', () {
      final m = FormModel(fields: fields, isEdit: true, initial: {'name': 'web', 'memory': 512, 'net0': 'a'});
      expect((m.isTouched, m.isDirty), (false, false));
      m.set('memory', '1024');
      m.set('net0', '');
      expect(m.changes(), {'memory': '1024'});
      expect(m.cleared(), ['net0']);
      m.set('memory', '512');
      expect(m.changes(), isEmpty);
      expect(m.nextEntry(fields[2]), 'net1');
    });

    test('what is missing or wrong stops it', () {
      final m = FormModel(fields: fields)..set('memory', '4');
      expect(m.problems().keys, {'name', 'memory'});
    });

    test('settings inside one line keep what the app doesn’t know', () {
      const parts = [FieldSpec('volume', defaultKey: true), FieldSpec('size'), FieldSpec('backup')];
      const line = 'local-lvm:vm-100-disk-0,size=32G,future=1';
      final v = parseProps(line, parts);
      expect(v, {'volume': 'local-lvm:vm-100-disk-0', 'size': '32G', 'future': '1'});
      expect(printProps(v, parts), line);
    });
  });

  group('consoles', () {
    test('DES, as the standard’s own example has it', () {
      expect(desBlock(_hex('0123456789abcdef'), _hex('133457799bbcdff1')), _hex('85e813540f0ab405'));
      expect(vncResponse(Uint8List(16), utf8.encode('secret12')), hasLength(16));
    });

    test('a screen draws, and a size that would fill the memory ends it', () async {
      Future<(Object?, RfbClient)> run(int w, int h, List<int> more) async {
        final input = StreamController<List<int>>();
        final done = Completer<Object?>();
        final c = RfbClient(input.stream, (_) {}, password: 'x', onDone: done.complete);
        input
          ..add(ascii.encode('RFB 003.008\n'))
          ..add([1, 1])
          ..add([0, 0, 0, 0])
          ..add([w >> 8, w & 255, h >> 8, h & 255, ...List.filled(16, 0), 0, 0, 0, 2, 0x76, 0x6d])
          ..add(more);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await input.close();
        return (await done.future, c);
      }

      // One raw rectangle of a single pixel at 1,0.
      final (end, ok) = await run(2, 1, [0, 0, 0, 1, 0, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 10, 20, 30, 0]);
      expect((end, ok.width, ok.height, ok.name), (null, 2, 1, 'vm'));
      expect(ok.pixels.sublist(4, 8), [10, 20, 30, 255]);
      final (error, _) = await run(16000, 16000, const []);
      expect(error, isA<ProtocolException>());
    });

    test('keys have the code of a US keyboard and the sign of X11', () {
      expect(keysymOf('a'), 0x61);
      expect(keysymOf('é'), 0xe9);
      expect(keysymOf('€'), 0x10020ac);
    });

    test('a Proxmox terminal signs in with its ticket and frames what is typed', () async {
      final got = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.method == 'POST') {
          req.response.write(
            jsonEncode({
              'data': {'port': '5900', 'ticket': 'PVEVNC:abc', 'user': 'root@pam'},
            }),
          );
          return req.response.close();
        }
        got.add(req.uri.query);
        // ignore: close_sinks, the client hangs up
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((m) {
          got.add(m is String ? m : utf8.decode(m as List<int>));
          if (got.length == 2) ws.add(utf8.encode('OKhello'));
        });
      });
      final client = ProxmoxClient(
        ProxmoxProduct.pve,
        profile: SystemProfile(
          id: 's',
          type: 'pve',
          name: 'lab',
          address: Uri.parse('http://127.0.0.1:${server.port}'),
          method: SystemAuthMethod.token,
          allowInsecureHttp: true,
        ),
        credentials: const SystemCredentials(username: 'root@pam', tokenId: 'root@pam!t', tokenSecret: 'S'),
      );
      final pipe = await TermproxyPipe.open(client, '/nodes/pve');
      expect(utf8.decode(await pipe.output.first), 'hello');
      pipe
        ..resize(80, 24)
        ..input('ls é\r');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(got[0], contains(Uri.encodeQueryComponent('PVEVNC:abc')));
      expect(got.sublist(1), ['root@pam!t:PVEVNC:abc\n', '1:80:24:', '0:6:ls é\r']);
      await pipe.close();
      await server.close(force: true);
    });
  });

  group('Portainer', () {
    test('a network says when an address lacks its subnet, and carries both kinds', () {
      expect(() => networkBody({'Name': 'n', 'Driver': 'bridge', 'range': '10.0.5.0/24'}), throwsFormatException);
      expect(() => networkBody({'Name': 'n', 'Driver': 'bridge', 'gateway6': 'fd00::1'}), throwsFormatException);
      final both = J(
        networkBody({
          'Name': 'n',
          'Driver': 'bridge',
          'subnet': '10.0.0.0/16',
          'subnet6': 'fd00::/64',
          'range6': 'fd00::100/120',
          'taken6': ['fd00::2'],
        }),
      );
      expect(both.boolean('EnableIPv6'), isTrue);
      expect(both.obj('IPAM').objs('Config').last.raw, {
        'Subnet': 'fd00::/64',
        'IPRange': 'fd00::100/120',
        'AuxiliaryAddresses': {'taken60': 'fd00::2'},
      });
      final second = J(networkBody({'Name': 'lan', 'Driver': 'from', 'from': 'lan-a', 'Attachable': true}));
      expect(second.obj('ConfigFrom').str('Network'), 'lan-a');
      expect(second.str('Scope'), 'swarm');
      expect(second.has('IPAM'), isFalse);
    });

    test('who may use a new thing is set after it is made, and its maker stays', () async {
      final c = FakePortainer(const {});
      c.results['POST /endpoints/1/docker/volumes/create'] = {
        'Name': 'data',
        'Portainer': {
          'ResourceControl': {
            'Id': 7,
            'UserAccesses': [
              {'UserId': 3},
            ],
          },
        },
      };
      final v = {
        'Name': 'data',
        accessKey: accessOf({
          '_teams': ['2'],
        }),
      };
      await callPortainer(c, 'POST', '/endpoints/1/docker/volumes/create', v, schema: null);
      expect(c.sent.map((s) => s.path), ['/endpoints/1/docker/volumes/create', '/resource_controls/7']);
      expect(c.sent.first.body, {'Name': 'data'});
      expect(c.sent.last.body, {
        'AdministratorsOnly': false,
        'Public': false,
        'Users': [3],
        'Teams': [2],
      });
      expect(accessOf(const {}), isNull);
    });

    test('a command for an agent carries its word, and nothing without one', () {
      expect(agentCommand('2.45.6'), isNot(contains('AGENT_SECRET')));
      expect(agentCommand('2.45.6', "it's"), contains(r"-e AGENT_SECRET='it'\''s' portainer/agent:2.45.6"));
      expect(podmanAgentCommand('2.45.6', 'x'), contains("-e AGENT_SECRET='x' docker.io/portainer/agent"));
    });

    test('a command keeps its words', () {
      for (final words in [
        ['nginx', '-g', 'daemon off;'],
        ['sh', '-c', 'echo "a  b" && it\'s'],
        ['', r'back\slash', 'two\nlines', 'tab\there'],
      ]) {
        expect(splitCommand(joinCommand(words)), words);
      }
      expect(splitCommand(r"""run 'a b' "c \"d\"" e\ f"""), ['run', 'a b', 'c "d"', 'e f']);
    });

    test('Docker’s log packets', () {
      final b = BytesBuilder()
        ..add([1, 0, 0, 0, 0, 0, 0, 3])
        ..add(utf8.encode('ab\n'))
        ..add([2, 0, 0, 0, 0, 0, 0, 2])
        ..add(utf8.encode('no'))
        // Cut off, as a long log is.
        ..add([1, 0, 0, 0, 255, 255, 255, 255, 0x78]);
      final all = b.toBytes();
      expect(looksPacked(all), isTrue);
      expect(unpackLog(all), [('ab\n', false), ('no', true), ('x', false)]);
    });

    test('a container goes through the form without losing a setting', () {
      final inspect = J({
        'Id': 'abc',
        'Name': '/web',
        'Config': {
          'Image': 'nginx:1',
          'Env': ['A=1', 'B=two words'],
          'Cmd': ['nginx', '-g', 'daemon off;'],
          'Labels': {'x': 'y'},
          'ExposedPorts': {'80/tcp': <String, Object?>{}},
        },
        'HostConfig': {
          'Binds': ['data:/data:ro'],
          'PortBindings': {
            '80/tcp': [
              {'HostIp': '', 'HostPort': '8080'},
            ],
          },
          'RestartPolicy': {'Name': 'unless-stopped'},
          'Memory': 536870912,
          'NetworkMode': 'shop',
          'OomScoreAdj': 7,
        },
      });
      final box = Box(
        const J({
          'Id': 'abc',
          'Names': ['/web'],
          'Image': 'nginx:1',
          'State': 'running',
        }),
      );
      final body = J.of(containerBody(containerValues(box, inspect), inspect)), host = body.obj('HostConfig');
      expect(body.strs('Cmd'), ['nginx', '-g', 'daemon off;']);
      expect(body.strs('Env'), ['A=1', 'B=two words']);
      expect(host.strs('Binds'), ['data:/data:ro']);
      expect(host.obj('PortBindings').objs('80/tcp').first.str('HostPort'), '8080');
      expect(host.integer('Memory'), 536870912);
      expect(host.obj('RestartPolicy').str('Name'), 'unless-stopped');
      expect(host.str('NetworkMode'), 'shop');
      // Not in the form, and still there.
      expect(host.integer('OomScoreAdj'), 7);
    });

    test('a service goes through the form without losing a setting', () {
      final spec = <String, dynamic>{
        'Name': 'web',
        'Labels': <String, dynamic>{},
        'Mode': <String, dynamic>{
          'Replicated': <String, dynamic>{'Replicas': 3},
        },
        'TaskTemplate': <String, dynamic>{
          'ContainerSpec': <String, dynamic>{
            'Image': 'nginx:1',
            'Env': ['A=1'],
            'Isolation': 'default',
          },
          'Placement': <String, dynamic>{
            'Constraints': ['node.role==worker'],
          },
          'ForceUpdate': 4,
        },
      };
      final v = serviceValues(J(spec), const {});
      applyService(spec, {...v, 'copies': 5}, const {}, const {}, const {});
      final task = J(spec).obj('TaskTemplate');
      expect(task.obj('ContainerSpec').str('Isolation'), 'default');
      expect(task.obj('Placement').strs('Constraints'), ['node.role==worker']);
      expect(task.integer('ForceUpdate'), 4);
      expect((readSpan('1h30m'), writeSpan(5400000000000), readSpan('')), (5400000000000, '1h30m', null));
      expect(() => readSpan('soon'), throwsFormatException);
    });

    test('a stack in a swarm counts what runs everywhere', () {
      AppStack stack(int on, int want) => AppStack(
        'shop',
        j: const J({'Id': 1, 'Type': 1, 'Status': 1}),
        services: [
          J({
            'Spec': {
              'Mode': {'Replicated': <String, Object?>{}},
            },
            'ServiceStatus': {'RunningTasks': on, 'DesiredTasks': want},
          }),
        ],
      );
      expect(stack(2, 2).state.$1, 'Running');
      expect(stack(1, 2).state.$1, '1 of 2 running');
    });
  });

  group('Kubernetes', () {
    test('amounts', () {
      expect((cpus('250m'), cpus('2'), cpus('1500000000n')), (0.25, 2, 1.5));
      expect((quantity('128Mi'), quantity('1G'), quantity('')), (134217728, 1000000000, 0));
    });

    test('YAML says what could be read as something else in quotes', () {
      expect(
        toYaml({
          'a': 'yes',
          'b': '012',
          'c': true,
          'd': ['x: y', '- z', '', null],
          'e': {'f.g/h': 'plain text'},
          'i': 'one\ntwo\n',
          'j': <String>[],
        }),
        'a: "yes"\n'
        'b: "012"\n'
        'c: true\n'
        'd:\n'
        '- "x: y"\n'
        '- "- z"\n'
        '- ""\n'
        '- null\n'
        'e:\n'
        '  f.g/h: plain text\n'
        'i: |\n'
        '  one\n'
        '  two\n'
        'j: []\n',
      );
    });

    test('an app is made of a service, a claim, a deployment and an ingress that fit each other', () {
      final parts = manifestsOf({
        'name': 'shop',
        'namespace': 'web',
        'image': 'nginx',
        'kind': 'Deployment',
        'replicas': '2',
        'env': 'A=1',
        'volumes': ['path=/data,size=1Gi'],
        'ports': ['container=80,service=8080'],
        'hosts': ['host=shop.example.com', 'host=shop.example.com,path=/admin,port=9000', 'host=b.example.com'],
      }, owner: 'ann');
      J of(Kind k) => J(parts.firstWhere((p) => p.$1 == k).$2);
      final pod = of(Kind.deployment).obj('spec').obj('template');
      expect(
        of(Kind.service).obj('spec').obj('selector').raw.entries.first.value,
        pod.obj('metadata').obj('labels').str('app'),
      );
      expect(
        pod.obj('spec').objs('volumes').first.obj('persistentVolumeClaim').str('claimName'),
        of(Kind.claim).obj('metadata').str('name'),
      );
      final path = of(Kind.ingress).obj('spec').objs('rules').first.obj('http').objs('paths').first;
      expect(path.obj('backend').obj('service').str('name'), 'shop');
      expect(path.obj('backend').obj('service').obj('port').integer('number'), 8080);
      final rules = of(Kind.ingress).obj('spec').objs('rules');
      expect(rules.map((r) => r.str('host')), ['shop.example.com', 'b.example.com']);
      expect(rules.first.obj('http').objs('paths').last.str('path'), '/admin');
    });

    test('a patch that comes too late says so', () async {
      final c = FakePortainer(const {})
        ..results['PATCH /x'] = const ServerException('the server rejected our request', status: 422, product: 'x');
      await expectLater(
        kubePatch(c, '/x', const [
          {'op': 'test', 'path': '/a', 'value': 1},
        ], type: jsonPatch),
        throwsA(isA<ClientException>()),
      );
    });
  });

  test('what reads like a secret is hidden in whatever a system answers', () {
    final shown = jsonEncode(
      redactInspect({
        'Env': ['PASS=hush1'],
        'spec': {
          'env': [
            {'name': 'PASS', 'value': 'hush2'},
          ],
        },
        'JoinTokens': {'Worker': 'x', 'WorkerToken': 'hush3'},
        'cipassword': 'hush4',
        'bindpw': 'hush5',
        'data': {'encryption-key': 'hush6'},
        'name': 'web',
      }),
    );
    expect(shown, isNot(contains('hush')));
    expect(shown, contains('web'));
  });

  test('every kind of system has a name of its own', () {
    expect({for (final t in systemTypes) t.id}, hasLength(systemTypes.length));
    expect({for (final t in systemTypes) t.name}, hasLength(systemTypes.length));
  });
}
