// Why did a workflow run stop? "Cancelled" can mean three things, and only one is worth simply running again.
//   node scripts/ci-why.mjs [run id]   (needs `gh`, signed in)
import { execFileSync } from 'node:child_process';

const gh = (...args) => execFileSync('gh', args, { encoding: 'utf8', maxBuffer: 1 << 26 });
const id = process.argv[2] ?? JSON.parse(gh('run', 'list', '-w', 'ios.yml', '-L', '1', '--json', 'databaseId'))[0].databaseId;
const { jobs } = JSON.parse(gh('api', `repos/{owner}/{repo}/actions/runs/${id}/jobs`));

export function why(job, notes = '') {
  if (job.status !== 'completed') return job.runner_id ? 'running' : 'waiting for a machine';
  if (['success', 'skipped'].includes(job.conclusion)) return job.conclusion;
  if (/exceeded the maximum execution time|TIMEOUT after/.test(notes) || job.conclusion === 'timed_out') return 'TIMED OUT: something hung. Read the log, do not run it again as it is';
  if (!job.runner_id) return 'NEVER STARTED: no machine was free. Run it again';
  return job.conclusion === 'cancelled' ? 'CANCELLED while running: by a person or a newer push' : 'FAILED';
}

if (process.argv[1] === import.meta.filename) {
  for (const job of jobs) {
    let notes = '';
    if (job.status === 'completed' && job.conclusion !== 'success') {
      const checks = JSON.parse(gh('api', `repos/{owner}/{repo}/check-runs/${job.id}/annotations`));
      notes = checks.map((a) => a.message).join('\n');
    }
    const step = job.steps?.find((s) => !['success', 'skipped', null].includes(s.conclusion));
    const minutes = job.started_at && job.completed_at ? ((new Date(job.completed_at) - new Date(job.started_at)) / 60_000).toFixed(1) : '–';
    console.log(`${job.name}: ${why(job, notes)}${step ? ` (step: ${step.name})` : ''}, ${minutes} min`);
    for (const line of notes.split('\n').filter(Boolean).slice(0, 5)) console.log(`    ${line}`);
  }
}
