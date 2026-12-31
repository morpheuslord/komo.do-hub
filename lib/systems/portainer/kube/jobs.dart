import 'package:flutter/material.dart';

import '../../../core/util/json.dart';
import '../../../features/logs/log_screen.dart';
import '../../../ui/icons.dart';
import '../../../ui/widgets/status.dart';
import '../../proxmox/words.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';
import 'pods.dart';

/// Work that starts by the clock.
class CronJobsList extends StatelessWidget {
  const CronJobsList({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo('/cron_jobs'),
    what: 'cron jobs',
    kind: Kind.cronJob,
    lost: 'They never start again, and the logs of their runs are deleted',
    isSystem: (j) => j.boolean('IsSystem'),
    row: (context, j) {
      final runs = j.objs('Jobs');
      final last = runs.isEmpty ? const J({}) : runs.last;
      final failed = last.str('Status') == 'Failed';
      return LinkRow(
        Ic.calendarClock,
        j.str('Name'),
        () => openPage<void>(context, _CronJob(system: system, env: env, job: j)),
        subtitle: dots([
          if (j.boolean('Suspend')) 'paused' else j.str('Schedule'),
          if (last.raw.isNotEmpty) '${failed ? 'failed' : 'last run'} ${age(last.str('StartTime'))}',
        ]),
        tone: failed ? Tone.danger : null,
      );
    },
  );
}

class _CronJob extends StatelessWidget {
  const _CronJob({required this.system, required this.env, required this.job});

  final String system;
  final Env env;
  final J job;

  @override
  Widget build(BuildContext context) {
    final ns = job.str('Namespace'), name = job.str('Name');
    final path = env.kube(Kind.cronJob.path(ns, name));
    return ObjectScreen(
      system: system,
      env: env,
      kind: Kind.cronJob,
      namespace: ns,
      name: name,
      lost: 'It never starts again, and the logs of its runs are deleted',
      about: (context, o) => [
        const PageHeader('Work'),
        FactsPanel(
          [
            ('State', o.obj('spec').boolean('suspend') ? 'Paused' : 'Starts by the clock'),
            ('When', o.obj('spec').str('schedule')),
            ('Time zone', o.obj('spec').str('timeZone')),
            ('Command', job.str('Command')),
            ('Last start', moment(o.obj('status').str('lastScheduleTime'))),
            ('Last success', moment(o.obj('status').str('lastSuccessfulTime'))),
            (
              'When one still runs',
              switch (o.obj('spec').str('concurrencyPolicy')) {
                'Forbid' => 'The next is left out',
                'Replace' => 'The next replaces it',
                _ => 'The next starts too',
              },
            ),
          ],
          mono: const {'When'},
        ),
        if (job.objs('Jobs').isNotEmpty) ...[
          const PageHeader('Runs'),
          LinkPanel([for (final r in job.objs('Jobs').reversed) jobRow(context, system, env, r)]),
        ],
      ],
      steps: (context, o) {
        final off = o.obj('spec').boolean('suspend');
        return [
          LinkRow(
            Ic.play,
            'Run it now',
            () => kubeAction(
              context,
              system: system,
              env: env,
              id: 'run:$ns/$name',
              label: 'Run $name now',
              confirm: 'It starts once in ${env.name}, beside its times',
              confirmLabel: 'Run',
              done: '$name runs',
              run: (client) async {
                final now = await readObject(client, env, Kind.cronJob, ns, name);
                await client.post(env.kube(Kind.job.list(ns)), body: jobFrom(now, DateTime.now()));
                return null;
              },
            ),
          ),
          LinkRow(
            off ? Ic.play : Ic.pause,
            off ? 'Start by the clock again' : 'Pause it',
            () => kubeAction(
              context,
              system: system,
              env: env,
              id: 'suspend:$ns/$name',
              label: off ? 'Resume $name' : 'Pause $name',
              done: off ? '$name starts by the clock again' : '$name is paused',
              run: (client) async {
                await kubePatch(client, path, {
                  'spec': {'suspend': !off},
                }, type: mergePatch);
                return null;
              },
            ),
          ),
        ];
      },
    );
  }
}

/// A run of a cron job outside its times.
Map<String, Object?> jobFrom(J cron, DateTime now) {
  final meta = cron.obj('metadata'), template = cron.obj('spec').obj('jobTemplate');
  final stamp = (now.millisecondsSinceEpoch ~/ 1000).toRadixString(36);
  final name = meta.str('name');
  return {
    'apiVersion': 'batch/v1',
    'kind': 'Job',
    'metadata': {
      'name': '${name.length > 45 ? name.substring(0, 45) : name}-now-$stamp',
      'namespace': meta.str('namespace'),
      if (template.obj('metadata').strMap('labels').isNotEmpty) 'labels': template.obj('metadata').strMap('labels'),
      'annotations': {...template.obj('metadata').strMap('annotations'), 'cronjob.kubernetes.io/instantiate': 'manual'},
      'ownerReferences': [
        {'apiVersion': 'batch/v1', 'kind': 'CronJob', 'name': name, 'uid': meta.str('uid'), 'controller': true},
      ],
    },
    'spec': template.obj('spec').raw,
  };
}

LinkRow jobRow(BuildContext context, String system, Env env, J j) {
  final failed = j.str('Status') == 'Failed';
  final done = j.str('Status') == 'Succeeded' || j.str('Status') == 'Completed';
  return LinkRow(
    failed
        ? Ic.circleX
        : done
        ? Ic.circleCheck
        : Ic.loader,
    j.str('Name'),
    () => openPage<void>(
      context,
      ObjectScreen(
        system: system,
        env: env,
        kind: Kind.job,
        namespace: j.str('Namespace'),
        name: j.str('Name'),
        about: (context, _) => [
          const PageHeader('Run'),
          FactsPanel([
            (
              'State',
              failed
                  ? 'Failed'
                  : done
                  ? 'Finished'
                  : 'Runs',
            ),
            if (failed) ('Why', j.str('FailedReason')),
            ('Started', moment(j.str('StartTime'))),
            ('Finished', moment(j.str('FinishTime'))),
            ('Took', j.str('Duration')),
            ('Command', j.str('Command')),
          ]),
        ],
        steps: (context, _) => [
          if (j.str('PodName').isNotEmpty)
            LinkRow(
              Ic.scrollText,
              'Log',
              () => openPage<void>(
                context,
                LogScreen(
                  source: KubeLog(
                    system: system,
                    env: env,
                    title: j.str('Name'),
                    from: [(j.str('Namespace'), j.str('PodName'), j.obj('Container').str('name'))],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
    subtitle: dots([
      failed
          ? 'Failed: ${j.str('FailedReason')}'
          : done
          ? 'Finished'
          : 'Runs',
      age(j.str('StartTime')),
      if (j.str('Duration').isNotEmpty) 'took ${j.str('Duration')}',
    ]),
    tone: failed ? Tone.danger : null,
  );
}

class JobsList extends StatelessWidget {
  const JobsList({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo('/jobs'),
    query: const {'includeCronJobChildren': true},
    what: 'jobs',
    kind: Kind.job,
    lost: 'Their logs are deleted too, and what still runs of them stops',
    isSystem: (j) => j.boolean('IsSystem'),
    remove: (client, j) => client.delete(
      env.kube(Kind.job.path(j.str('Namespace'), j.str('Name'))),
      query: const {'propagationPolicy': 'Background'},
    ),
    row: (context, j) => jobRow(context, system, env, j),
  );
}
