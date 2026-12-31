import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/area.dart';
import '../forms/form_model.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import 'changer_screen.dart';
import 'models.dart';

/// Backups on tape: drives, changers, tapes, pools, keys and jobs.

const _drive = '/tape/drive/{drive}';

String? driveBusy(J j) => j.str('state').isEmpty ? null : j.str('state');

final _driveSteps = <AreaStep>[
  const AreaStep('Eject', Ic.logOut, 'POST', '$_drive/eject-media'),
  const AreaStep('Rewind', Ic.rewind, 'POST', '$_drive/rewind'),
  AreaStep(
    'Read the label',
    Ic.tag,
    'GET',
    '$_drive/read-label',
    confirm: (_) => 'Moves the tape and can take minutes',
    answer: _pairs,
  ),
  const AreaStep(
    'Label the tape',
    Ic.tags,
    'POST',
    '$_drive/label-media',
    plan: FormPlan(note: 'Only an empty tape takes a label'),
    submit: 'Write the label',
  ),
  const AreaStep(
    'Label every tape by its barcode',
    Ic.scanBarcode,
    'POST',
    '$_drive/barcode-label-media',
    plan: FormPlan(),
    submit: 'Label them',
    when: _hasChanger,
  ),
  const AreaStep(
    'Take inventory',
    Ic.listChecks,
    'PUT',
    '$_drive/inventory',
    plan: FormPlan(note: 'Loads tapes it doesn’t know one by one, which takes long'),
    submit: 'Start',
    when: _hasChanger,
  ),
  const AreaStep(
    'Read the catalog',
    Ic.bookOpen,
    'POST',
    '$_drive/catalog',
    plan: FormPlan(note: 'Lists what is on the tape, for a server that doesn’t know it yet'),
    submit: 'Read',
  ),
  const AreaStep(
    'Get a key from the tape',
    Ic.keyRound,
    'POST',
    '$_drive/restore-key',
    plan: FormPlan(),
    submit: 'Restore',
    done: 'The key is restored',
  ),
  AreaStep(
    'Load a tape by its label',
    Ic.logIn,
    'POST',
    '$_drive/load-media',
    plan: const FormPlan(),
    submit: 'Load',
    when: _hasChanger,
  ),
  AreaStep(
    'Clean the drive',
    Ic.sparkles,
    'PUT',
    '$_drive/clean',
    confirm: (_) => 'Needs a cleaning tape in the changer',
    when: _hasChanger,
  ),
  AreaStep(
    'Format the tape',
    Ic.eraser,
    'POST',
    '$_drive/format-media',
    plan: const FormPlan(note: 'With a label given, it stops when another tape is in the drive'),
    confirm: (_) => 'Everything on the tape in this drive is lost for good, with its catalog',
    destructive: true,
    typed: true,
    submit: 'Format',
  ),
];

bool _hasChanger(J j) => j.str('changer').isNotEmpty;

String? _pairs(Object? a) => J.of(a).raw.entries.map((e) => '${e.key}: ${e.value}').join('\n');

final tapeDrives = Area(
  'Drives',
  Ic.cassetteTape,
  '/tape/drive',
  query: const {'query-activity': 1},
  item: '/config/drive/{name}',
  createPath: '/config/drive',
  line: (j) => dots([j.str('vendor'), j.str('model'), j.str('path'), if (_hasChanger(j)) 'in ${j.str('changer')}']),
  state: (j) => driveBusy(j) == null
      ? (Fmt.state(j.str('activity', 'no-activity') == 'no-activity' ? 'Idle' : j.str('activity')), Tone.success)
      : ('Busy', Tone.busy),
  create: FormPlan(pickers: {'path': _scan('/tape/scan-drives')}),
  createLabel: 'Add drive',
  empty: 'No tape drives',
  placeOf: (j) => {'drive': j.str('name')},
  steps: [
    AreaStep.open(
      'What it does now',
      Ic.scrollText,
      (s, p, j) => TaskScreen(system: s, upid: j.str('state')),
      when: (j) => j.str('state').startsWith('UPID:'),
    ),
    ..._driveSteps,
  ],
  children: const [
    Area('Drive and tape', Ic.activity, '$_drive/status', single: true, edits: false),
    Area('Statistics of the tape', Ic.chartLine, '$_drive/volume-statistics', single: true, edits: false),
    Area('Memory of the cartridge', Ic.memoryStick, '$_drive/cartridge-memory', reads: false),
    Area('Tapes in the changer', Ic.listTree, '$_drive/inventory', reads: false, idKey: 'label-text'),
  ],
  deleteText: (_) => 'Only the entry is removed',
);

Picker _scan(String path) =>
    (s) async => [
      for (final j in jList(await s.client.get(path)))
        Choice(j.str('path'), detail: dots([j.str('vendor'), j.str('model'), j.str('serial')])),
    ];

final changers = Area(
  'Changers',
  Ic.blocks,
  '/tape/changer',
  item: '/config/changer/{name}',
  createPath: '/config/changer',
  subtitle: 'Libraries that load tapes by themselves',
  line: (j) => dots([j.str('vendor'), j.str('model'), j.str('path')]),
  create: FormPlan(pickers: {'path': _scan('/tape/scan-changers')}),
  createLabel: 'Add changer',
  empty: 'No changers',
  steps: [
    AreaStep.open(
      'Slots and tapes',
      Ic.layoutGrid,
      (s, p, j) => ChangerScreen(system: s, name: j.str('name')),
      primary: true,
    ),
  ],
  deleteText: (_) => 'Only the entry is removed. A drive that uses it has to go first',
);

final tapes = Area(
  'Tapes',
  Ic.archive,
  '/tape/media/list',
  query: const {'update-status': 0},
  item: '/tape/media/list/{uuid}/status',
  idKey: 'uuid',
  reads: false,
  edits: false,
  deletes: false,
  name: (j) => j.str('label-text'),
  line: (j) => dots([
    j.str('pool', 'in no pool'),
    j.str('media-set-name'),
    switch (j.str('location')) {
      'offline' => 'on a shelf',
      final l => l.replaceFirst('online-', 'in ').replaceFirst('vault-', 'in the vault '),
    },
    if (j.number('bytes-used') > 0) Fmt.bytes(j.number('bytes-used')),
  ]),
  state: (j) => switch (j.str('status')) {
    _ when flag(j, 'expired') => ('Expired', Tone.idle),
    'damaged' => ('Damaged', Tone.danger),
    'retired' => ('Retired', Tone.idle),
    'full' => ('Full', Tone.success),
    'writable' => ('Can be written', Tone.success),
    _ => ('Unknown', Tone.idle),
  },
  empty: 'No tapes known yet. Label one in a drive first',
  steps: [
    AreaStep(
      'Set where it is',
      Ic.mapPin,
      'POST',
      '/tape/media/move',
      plan: const FormPlan(note: 'The name of a vault, or empty for here', hidden: {'uuid', 'label-text'}),
      values: (j) => {'uuid': j.str('uuid')},
      submit: 'Save',
    ),
    AreaStep(
      'Set its state',
      Ic.tag,
      'POST',
      '/tape/media/list/{uuid}/status',
      plan: const FormPlan(note: 'Empty lets the server decide again'),
      submit: 'Save',
    ),
    AreaStep(
      'Forget it',
      Ic.trash2,
      'GET',
      '/tape/media/destroy',
      values: (j) => {'uuid': j.str('uuid'), 'force': 1},
      confirm: (j) =>
          'The server forgets the tape ${j.str('label-text')} and what is on it. The tape itself isn’t changed, and can '
          'be read in again with its catalog',
      destructive: true,
      typed: true,
      done: 'Forgotten',
    ),
  ],
  children: const [],
);

final pools = Area(
  'Pools',
  Ic.layers,
  '/config/media-pool',
  item: '/config/media-pool/{name}',
  subtitle: 'Which tapes are used together, and how long they are kept',
  line: (j) => dots([
    if (j.str('allocation').isNotEmpty) 'new set: ${j.str('allocation')}',
    if (j.str('retention').isNotEmpty) 'keep: ${j.str('retention')}',
    if (j.str('encrypt').isNotEmpty) 'encrypted',
    first(j.str('comment')),
  ]),
  create: FormPlan(
    tweaks: {
      'allocation': (f) => f.copyWith(
        label: 'When a new set of tapes starts',
        help: '"continue" goes on with the last, "always" starts one each time, or a time like sat',
      ),
      'retention': (f) =>
          f.copyWith(label: 'How long tapes are kept', help: '"overwrite", "keep" for good, or a time like 4 weeks'),
      'template': (f) => f.copyWith(label: 'Name of a set', help: '%c stands for the time'),
      'encrypt': (f) => f.copyWith(label: 'Encrypt with'),
    },
  ),
  createLabel: 'Add pool',
  empty: 'No pools',
  deleteText: (_) => 'Only the pool is removed. The tapes keep their data',
);

final tapeKeys = Area(
  'Tape keys',
  Ic.keyRound,
  '/config/tape-encryption-keys',
  item: '/config/tape-encryption-keys/{fingerprint}',
  name: (j) => j.str('hint', j.str('fingerprint')),
  line: (j) => dots([j.str('fingerprint'), when(j, 'created')]),
  create: const FormPlan(note: 'Write the password down: without it the tapes can’t be read on another server'),
  createLabel: 'Add key',
  empty: 'No keys',
  edits: false,
  steps: [
    const AreaStep(
      'Change the password',
      Ic.squareAsterisk,
      'PUT',
      '/config/tape-encryption-keys/{fingerprint}',
      plan: FormPlan(hidden: {'digest'}),
      submit: 'Change',
    ),
  ],
  deleteText: (_) =>
      'Tapes written with it can’t be read until the key is restored from such a tape, with its password',
  typedDelete: true,
);

const _tapePlan = FormPlan(
  groups: [
    FormGroup('What', ['id', 'store', 'ns', 'max-depth', 'latest-only', 'group-filter']),
    FormGroup('Where to', ['pool', 'drive']),
    FormGroup('When', ['schedule']),
    FormGroup('After it', ['eject-media', 'export-media-set']),
  ],
);

final tapeJobs = Area(
  'Tape jobs',
  Ic.calendarClock,
  '/tape/backup',
  item: '/config/tape-backup-job/{id}',
  createPath: '/config/tape-backup-job',
  subtitle: 'Datastores to tape on a schedule',
  line: (j) => dots([
    '${j.str('store')} to ${j.str('pool')}',
    jobTimes(j),
    if (j.str('next-media-label').isNotEmpty) 'tape ${j.str('next-media-label')}',
  ]),
  state: lastRun,
  create: _tapePlan,
  preset: const {'schedule': 'daily'},
  createLabel: 'Add job',
  empty: 'Nothing goes to tape on a schedule',
  tools: [
    AreaStep(
      'Back up to tape now',
      Ic.play,
      'POST',
      '/tape/backup',
      plan: _tapePlan,
      confirm: (_) => 'Tapes of the pool that are past their time are written over',
      submit: 'Back up',
      primary: true,
    ),
  ],
  steps: [const AreaStep('Run now', Ic.play, 'POST', '/tape/backup/{id}', primary: true), lastLog],
  deleteText: (_) => 'The job no longer runs. Tapes stay as they are',
);

final tapeSets = Area(
  'Restore from tape',
  Ic.archiveRestore,
  '/tape/media/media-sets',
  idKey: 'media-set-uuid',
  reads: false,
  edits: false,
  deletes: false,
  subtitle: 'Sets of tapes, what is on them, and bringing it back',
  name: (j) => j.str('media-set-name'),
  line: (j) => dots([j.str('pool'), when(j, 'media-set-ctime')]),
  empty: 'No tapes were written yet',
  placeOf: (j) => {'media-set-uuid': j.str('media-set-uuid')},
  steps: [
    AreaStep(
      'Restore',
      Ic.archiveRestore,
      'POST',
      '/tape/restore',
      plan: FormPlan(
        note:
            'Datastore: the one to restore into, or source=target for each. Snapshots: empty for all, or like '
            'main:vm/100/2026-12-30T10:00:00Z. What is there already is skipped',
        groups: const [
          FormGroup('Restore', ['store', 'drive', 'snapshots', 'namespaces', 'owner']),
        ],
        hidden: const {'media-set'},
        tweaks: {'store': (f) => f.copyWith(label: 'Datastore')},
      ),
      values: (j) => {'media-set': j.str('media-set-uuid')},
      primary: true,
    ),
    AreaStep.open('What is on it', Ic.listTree, (s, p, j) => TapeContentScreen(system: s, set: j)),
  ],
);

final tapeEntries = <Entry>[tapeSets, tapeJobs, tapes, tapeDrives, changers, pools, tapeKeys];
