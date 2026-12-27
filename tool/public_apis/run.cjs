const fs = require('node:fs');
const {spawnSync} = require('node:child_process');
const {getIntrospectionQuery} = require('graphql');
const {select, render, snapshots} = require('./prepare.cjs');

const stages = ['raw', 'schema', 'compilation', 'typed', 'replay'];
const skipped = {status: 'skipped'};
const failed = {status: 'failed'};

function read(id, stage) {
  const file = 'cache/' + id + '.' + stage + '.json';
  return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) : undefined;
}

function execute(command, args, env) {
  const result = spawnSync(command, args, {stdio: 'inherit', env: {...process.env, ...env}});
  if (result.error) throw result.error;
  return result.status === 0;
}

// Run each batch once. Only local analysis can be repeated to isolate a
// changed constructor or getter. Never restart a batch of HTTP requests.
function run({rows, checks}, replay, fallback, exec = execute) {
  const results = Object.fromEntries(rows.map(c =>
    [c.id, Object.fromEntries(stages.map(stage => [stage, skipped]))]));
  const failures = [];
  function command(program, args, env) {
    if (exec(program, args, env)) return true;
    failures.push([program, ...args].join(' '));
    return false;
  }
  function dart(...args) {
    return command('dart', ['run', ...args]);
  }
  const restore = (replay || fallback) && snapshots(replay || fallback);
  fs.writeFileSync('cases.json', JSON.stringify(rows, null, 2));
  fs.copyFileSync('cases.json', 'cache/cases.json');
  if (!replay) {
    fs.writeFileSync('introspection.graphql', getIntrospectionQuery());
    dart('bin/raw.dart');
    dart('bin/metadata.dart');
  }

  for (const c of rows) {
    const {id, schema} = c;
    const r = results[id];
    if (!replay) r.raw = read(id, 'raw') ?? failed;
    if (schema) {
      r.schema = {...results[schema].schema, source: schema};
    } else {
      r.schema = read(id, 'introspection') ?? (r.raw.status === 'ok' ? failed : skipped);
      if (restore && r.schema.status !== 'ok') {
        try {
          restore(c, '.intro');
          r.schema = replay ? {status: 'reused'} :
            {...r.schema, liveStatus: r.schema.status, status: 'reused'};
          console.log('Reusing schema snapshot', id);
        } catch (e) {
          console.error(e.message);
          r.schema = {...r.schema, status: 'failed', cacheError: e.message};
        }
      }
    }
    if (replay) {
      try {
        restore(c, '.typed');
      } catch (e) {
        console.error(e.message);
        r.typed = {status: 'failed', cacheError: e.message};
      }
    }
  }

  command('node', ['reference.cjs']);
  dart('bin/compare.dart');
  const valid = rows.filter(({id}) => {
    if (!['ok', 'reused'].includes(results[id].schema.status)) return false;
    results[id].compilation = failed;
    return ['ok', 'catalog only'].includes(read(id, 'ref')?.reference);
  });

  if (valid.length) dart('bin/generate.dart', ...valid.map(c => c.id));
  const generated = valid.filter(({id}) => {
    const report = read(id, 'gen');
    return report?.preserve > 0 && !report.error;
  });
  if (generated.length) {
    dart('build_runner', 'build');
    dart('build_runner', 'build', '--only-check');
  }
  const ready = generated.filter(({id}) => {
    const path = 'lib/' + id + '/api.fetch_quest';
    if (!fs.existsSync(path + '.dart') ||
        !fs.readFileSync(path + '.dart').equals(fs.readFileSync('cache/' + id + '.expected'))) {
      console.error('Missing or different builder output', id);
      return false;
    }
    return dart('fetch_quest', 'generate', '--config', path + '.yaml', '--check');
  });

  function writeChecks(batch) {
    const dart = render(batch, checks);
    fs.writeFileSync('bin/typed.dart', dart);
    fs.writeFileSync('bin/replay.dart', dart.replaceAll('/api.fetch_quest.dart', '/preserve.dart'));
  }
  function analyze(batch, all = false) {
    if (!batch.length) return [];
    writeChecks(batch);
    const paths = all ? [] : ['bin', ...batch.map(c => 'lib/' + c.id)];
    if (command('dart', ['analyze', '--fatal-infos', ...paths])) return batch;
    if (batch.length === 1) return [];
    const middle = Math.floor(batch.length / 2);
    return [...analyze(batch.slice(0, middle)), ...analyze(batch.slice(middle))];
  }
  const compiled = analyze(ready, true);
  for (const {id} of compiled) results[id].compilation = {status: 'ok'};
  for (const stage of ['typed', 'replay']) {
    const offline = replay || stage === 'replay';
    const batch = compiled.filter(({id}) => offline
      ? fs.existsSync('cache/' + id + '.typed') : results[id].raw.status === 'ok');
    if (!batch.length) continue;
    writeChecks(batch);
    command('dart', ['run', 'bin/' + stage + '.dart'], {STAGE: stage, REPLAY: offline ? '1' : '0'});
    for (const {id} of batch) results[id][stage] = read(id, stage) ?? failed;
  }

  console.log(replay ? 'Offline replay results' : 'Live results');
  const summary = {};
  for (const stage of stages) {
    const counts = {};
    for (const {id, schema} of rows) {
      if (stage === 'schema' && schema) continue;
      const {status} = results[id][stage];
      counts[status] = (counts[status] ?? 0) + 1;
    }
    summary[stage] = counts;
    console.log(stage, counts);
  }
  const ok = !failures.length && stages.every(stage => {
    if (stage === 'raw' && replay) return true;
    return rows.every(({id}) =>
      results[id][stage].status === (stage === 'schema' && replay ? 'reused' : 'ok'));
  });
  const report = {mode: replay ? 'replay' : 'live', ok, summary, failures, results};
  fs.writeFileSync('results.json', JSON.stringify(report, null, 2) + '\n');
  console.log('Per-case results:', process.cwd() + '/results.json');
  return report;
}

module.exports = run;
if (require.main === module) {
  const [, , only, replay, fallback] = process.argv;
  const selection = select(require('./cases.json'), fs.readFileSync('typed.dart.in', 'utf8'), only);
  if (!run(selection, replay, fallback).ok) process.exitCode = 1;
}
