import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../areas/area.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import 'models.dart';

/// The jobs of Backup Server. Each shows on its own page for the whole
/// server, and on the page of a datastore only its own.
bool _here(J j, Place p) => p['store'] == null || j.str('store') == p['store'];

const _keeps = [
  'keep-last', 'keep-hourly', 'keep-daily', 'keep-weekly', 'keep-monthly', 'keep-yearly', //
];

String keepWords(J j) {
  final parts = [
    for (final k in _keeps)
      if (j.integer(k) > 0) '${j.integer(k)} ${k.substring(5)}',
  ];
  return parts.isEmpty ? 'keeps everything' : 'keeps ${parts.join(', ')}';
}

final collection = Area(
  'Garbage collection',
  Ic.recycle,
  '/admin/gc',
  item: '/admin/gc/{store}',
  reads: false,
  subtitle: 'Frees the space of removed backups',
  note:
      'Removing backups frees no space by itself. This does, for data nothing has used for a day: until then it counts as '
      'waiting',
  keep: _here,
  name: (j) => j.str('store'),
  line: (j) => dots([
    jobTimes(j),
    if (j.number('disk-bytes') > 0) '${Fmt.bytes(j.number('disk-bytes'))} stored',
    if (j.number('removed-bytes') > 0) 'freed ${Fmt.bytes(j.number('removed-bytes'))}',
    if (j.number('pending-bytes') > 0) '${Fmt.bytes(j.number('pending-bytes'))} waiting',
  ]),
  state: lastRun,
  deletes: false,
  edits: false,
  placeOf: (j) => {'name': j.str('store')},
  steps: [
    const AreaStep('Run now', Ic.play, 'POST', '/admin/datastore/{store}/gc', primary: true),
    AreaStep(
      'Change the schedule',
      Ic.calendarClock,
      'PUT',
      '/config/datastore/{name}',
      plan: const FormPlan(
        groups: [
          FormGroup('When', ['gc-schedule']),
        ],
        rest: false,
      ),
      preset: (j) => {'gc-schedule': j.strOrNull('schedule') ?? 'daily'},
    ),
    AreaStep(
      'Turn the schedule off',
      Ic.calendarOff,
      'PUT',
      '/config/datastore/{name}',
      values: (_) => const {'delete': 'gc-schedule'},
      confirm: (j) => 'Space of removed backups on ${j.str('store')} is then only freed when you run it yourself',
      when: (j) => j.str('schedule').isNotEmpty,
    ),
    lastLog,
  ],
);

final pruneJobs = Area(
  'Prune jobs',
  Ic.scissors,
  '/admin/prune',
  item: '/config/prune/{id}',
  createPath: '/config/prune',
  subtitle: 'Remove old backups by rules',
  keep: _here,
  name: (j) => first(j.str('comment')).isNotEmpty
      ? first(j.str('comment'))
      : dots([j.str('store'), j.str('ns')]).isEmpty
      ? j.str('id')
      : '${j.str('store')}${j.str('ns').isEmpty ? '' : '/${j.str('ns')}'}',
  line: (j) => dots([keepWords(j), jobTimes(j)]),
  state: (j) => flag(j, 'disable') ? onOff(j, disable: 'disable') : lastRun(j),
  create: _prunePlan,
  preset: const {'schedule': 'daily'},
  createLabel: 'Add job',
  empty: 'Nothing is pruned on a schedule',
  steps: [
    AreaStep(
      'Run now',
      Ic.play,
      'POST',
      '/admin/prune/{id}/run',
      primary: true,
      confirm: (j) =>
          'Every backup in ${j.str('store')} that the rules don’t keep is removed for good: ${keepWords(j)}',
      destructive: true,
    ),
    AreaStep(
      'Turn on',
      Ic.power,
      'PUT',
      '/config/prune/{id}',
      values: (_) => const {'delete': 'disable'},
      when: (j) => flag(j, 'disable'),
    ),
    AreaStep(
      'Turn off',
      Ic.powerOff,
      'PUT',
      '/config/prune/{id}',
      values: (_) => const {'disable': true},
      when: (j) => !flag(j, 'disable'),
    ),
    lastLog,
  ],
  deleteText: (_) => 'The job no longer runs. Backups stay as they are',
);

const _prunePlan = FormPlan(
  note: 'With no number to keep, a job keeps everything',
  groups: [
    FormGroup('Where', ['id', 'store', 'ns', 'max-depth']),
    FormGroup('When', ['schedule', 'disable']),
    FormGroup('Keep', _keeps),
    FormGroup('About it', ['comment']),
  ],
);

final verifyJobs = Area(
  'Verify jobs',
  Ic.shieldCheck,
  '/admin/verify',
  item: '/config/verify/{id}',
  createPath: '/config/verify',
  subtitle: 'Read backups again to find damage',
  keep: _here,
  name: (j) => first(j.str('comment')).isNotEmpty
      ? first(j.str('comment'))
      : '${j.str('store')}${j.str('ns').isEmpty ? '' : '/${j.str('ns')}'}',
  line: (j) => dots([
    if (flag(j, 'ignore-verified', true))
      j.integer('outdated-after') > 0 ? 'again after ${j.integer('outdated-after')} days' : 'each one once'
    else
      'every one, every time',
    jobTimes(j),
  ]),
  state: lastRun,
  create: FormPlan(
    groups: const [
      FormGroup('Where', ['id', 'store', 'ns', 'max-depth']),
      FormGroup('When', ['schedule', 'ignore-verified', 'outdated-after']),
      FormGroup('About it', ['comment']),
    ],
    tweaks: {
      'ignore-verified': (f) => f.copyWith(label: 'Skip what was verified'),
      'outdated-after': (f) => f.copyWith(label: 'Verify again after, in days'),
    },
  ),
  preset: const {'schedule': 'daily', 'ignore-verified': true, 'outdated-after': 30},
  createLabel: 'Add job',
  empty: 'Nothing is verified on a schedule',
  steps: [const AreaStep('Run now', Ic.play, 'POST', '/admin/verify/{id}/run', primary: true), lastLog],
  deleteText: (_) => 'The job no longer runs',
);

final syncJobs = Area(
  'Sync jobs',
  Ic.refreshCw,
  '/admin/sync',
  item: '/config/sync/{id}',
  createPath: '/config/sync',
  subtitle: 'Copy backups from or to another server',
  query: const {'sync-direction': 'all'},
  keep: _here,
  name: (j) => first(j.str('comment')).isNotEmpty ? first(j.str('comment')) : j.str('id'),
  line: (j) {
    final there = '${j.str('remote').isEmpty ? '' : '${j.str('remote')}:'}${j.str('remote-store')}';
    return dots([
      j.str('sync-direction') == 'push' ? '${j.str('store')} to $there' : '$there to ${j.str('store')}',
      jobTimes(j),
    ]);
  },
  state: lastRun,
  types: const {'pull': 'Copy from another server or store', 'push': 'Copy to another server'},
  typeOf: (j) => j.str('sync-direction', 'pull'),
  kindKey: 'sync-direction',
  create: FormPlan(
    note: 'Without a remote it copies between datastores of this server',
    groups: const [
      FormGroup('This server', ['id', 'store', 'ns', 'owner']),
      FormGroup('The other side', ['remote', 'remote-store', 'remote-ns']),
      FormGroup('When', ['schedule', 'run-on-mount', 'unmount-on-done']),
      FormGroup('What', [
        'group-filter',
        'max-depth',
        'transfer-last',
        'remove-vanished',
        'verified-only',
        'encrypted-only',
      ]),
      FormGroup('Speed', ['rate-in', 'burst-in', 'rate-out', 'burst-out', 'worker-threads'], open: false),
      FormGroup('About it', ['comment']),
    ],
    tweaks: {
      'store': (f) => f.copyWith(label: 'Datastore here'),
      'remove-vanished': (f) => f.copyWith(
        label: 'Remove what is gone at the source',
        help: 'Backups that were removed there are then removed in the copy too',
      ),
      'group-filter': (f) =>
          f.copyWith(help: 'Like type:vm, group:vm/100 or regex:^vm/1. Put exclude: before one to skip it'),
    },
  ),
  preset: const {'schedule': 'hourly'},
  createLabel: 'Add job',
  empty: 'Nothing is copied to or from another server',
  steps: [
    AreaStep(
      'Run now',
      Ic.play,
      'POST',
      '/admin/sync/{id}/run',
      primary: true,
      confirm: (j) => flag(j, 'remove-vanished')
          ? 'Backups that are gone at the source are removed from the copy too'
          : 'Copies what is new',
    ),
    lastLog,
  ],
  deleteText: (_) => 'The job no longer runs. What it copied stays',
);
