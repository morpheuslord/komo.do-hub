import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/models/edits.dart';
import 'package:komodo_hub/core/models/resources.dart';
import 'package:komodo_hub/core/util/json.dart';

void main() {
  group('StackSource', () {
    test('files on the server come first, then a repo, then the UI', () {
      expect(StackSource.of(const J({'files_on_host': true, 'repo': 'a/b'})), StackSource.host);
      expect(StackSource.of(const J({'repo': 'a/b', 'file_contents': 'services: {}'})), StackSource.git);
      expect(StackSource.of(const J({'linked_repo': 'r1'})), StackSource.git);
      expect(StackSource.of(const J({'file_contents': 'services: {}'})), StackSource.ui);
      expect(StackSource.of(const J({})), StackSource.ui);
    });
  });

  group('configChanges', () {
    test('sends only the fields that changed', () {
      final base = stackFields(
        const J({
          'file_contents': 'services: {}',
          'environment': 'A=1',
          'file_paths': ['compose.yaml'],
        }),
      );
      final current = {
        ...base,
        'environment': 'A=2',
        'file_paths': <String>['compose.yaml'],
      };
      expect(configChanges(base, current), {'environment': 'A=2'});
    });

    test('Komodo defaults count as the stored value', () {
      final base = stackFields(const J({}));
      expect(base['auto_pull'], isTrue);
      expect(base['send_alerts'], isTrue);
      expect(base['branch'], 'main');
      expect(base['env_file_path'], '.env');
      expect(configChanges(base, {...base}), isEmpty);
    });

    test('compares lists by their items', () {
      expect(
        configChanges(
          {
            'p': <String>['a'],
          },
          {
            'p': <String>['a', 'b'],
          },
        ),
        {
          'p': ['a', 'b'],
        },
      );
    });
  });

  group('deployments', () {
    const config = J({
      'image': {
        'type': 'Image',
        'params': {'image': 'nginx:1'},
      },
      'ports': '80:80',
    });

    test('sends a changed image in the {type, params} shape', () {
      final base = deploymentFields(config);
      final changes = deploymentChanges(base, {...base, 'image': ' nginx:2 '});
      expect(changes, {
        'image': {
          'type': 'Image',
          'params': {'image': 'nginx:2'},
        },
      });
    });

    test('a deployment of a build keeps its image', () {
      const build = J({
        'image': {
          'type': 'Build',
          'params': {'build_id': 'b1'},
        },
      });
      final base = deploymentFields(build);
      expect(base['image'], isNull);
      expect(deploymentBuildId(build), 'b1');
      expect(deploymentChanges(base, {...base, 'environment': 'A=1'}), {'environment': 'A=1'});
    });

    test('Komodo’s default network is host', () {
      expect(deploymentFields(const J({}))['network'], 'host');
    });
  });

  group('checks', () {
    test('an empty compose file', () {
      expect(composeProblems('  \n'), ['The compose file is empty']);
    });

    test('tabs in indentation', () {
      final problems = composeProblems('services:\n\tweb:\n\t\timage: nginx');
      expect(problems.single, contains('Lines 2, 3 are indented with a tab'));
    });

    test('a file without services', () {
      expect(composeProblems('volumes:\n  data: {}'), ['There’s no top level services: section']);
      expect(composeProblems('include:\n  - other.yaml'), isEmpty);
      expect(composeProblems('services:\n  web:\n    image: nginx'), isEmpty);
    });

    test('KEY=value lines', () {
      expect(keyValueProblems('A=1\n# note\n\nB: 2\n- C=3'), isEmpty);
      expect(keyValueProblems('A=1\nnot a pair'), ['Line 2 isn’t KEY=value']);
      expect(keyValueProblems('8080', what: 'host:container'), ['Line 1 isn’t host:container']);
    });

    test('lists one per line or by comma', () {
      expect(splitList(' a.yaml\n\nb.yaml, c.yaml '), ['a.yaml', 'b.yaml', 'c.yaml']);
    });
  });

  test('write request names follow Komodo’s', () {
    expect(ResourceKind.stack.createRequest, 'CreateStack');
    expect(ResourceKind.deployment.updateRequest, 'UpdateDeployment');
    expect(ResourceKind.sync.deleteRequest, 'DeleteResourceSync');
    expect(ResourceKind.build.deleteRequest, 'DeleteBuild');
  });
}
