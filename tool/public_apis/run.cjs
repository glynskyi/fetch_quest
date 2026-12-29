const fs = require('node:fs');
const {spawnSync} = require('node:child_process');
const {getIntrospectionQuery} = require('graphql');
const {select, render, snapshots} = require('./prepare.cjs');

const stages = ['raw', 'schema', 'metadata', 'compilation', 'typed', 'replay'];
const skipped = {status: 'skipped', attempted: false};
const failed = {status: 'failed'};

function read(id, stage) {
  const file = 'cache/' + id + '.' + stage + '.json';
  return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) : undefined;
}

// Only expose request diagnostics, never the metadata lists or error payload.
function requestDetails(saved) {
  if (!saved) return;
  const details = {};
  for (const key of ['status', 'attempted', 'http', 'retryAfter', 'suppressedBy',
    'reason', 'failureKind', 'requestStage', 'timeoutPhase']) {
    if (key in saved) details[key] = saved[key];
  }
  return details;
}

function metadata(id, schema) {
  if (!['ok', 'reused'].includes(schema.status)) return skipped;
  const fields = ['oneOf', 'specifiedBy', 'repeatable'];
  let saved;
  try {
    saved = read(id, 'metadata');
    if (saved !== undefined && (!saved || typeof saved !== 'object' || Array.isArray(saved) ||
        fields.some(key => key in saved && !Array.isArray(saved[key])))) {
      throw new SyntaxError('Invalid metadata shape');
    }
  } catch (error) {
    if (!(error instanceof SyntaxError)) throw error;
    // Keep the original snapshot intact. Move only our staged copy out of
    // the OneOf check's path so independent cases still run.
    const file = 'cache/' + id + '.metadata.json';
    fs.renameSync(file, file + '.invalid');
    return {status: 'unavailable', origin: schema.origin, counts: {},
      ...(schema.status === 'reused' && {attempted: false}),
      reason: 'Invalid optional metadata'};
  }
  const counts = {};
  for (const field of fields) {
    if (Array.isArray(saved?.[field])) counts[field] = saved[field].length;
  }
  // Older caches contain only the lists, an unavailable flag, or no file.
  // Never attribute the cached request's HTTP outcome to the current run.
  if (schema.status === 'reused') {
    const status = Object.keys(counts).length ? 'reused' :
      saved?.status === 'unsupported' ? 'unsupported' : 'unavailable';
    return {status, attempted: false, origin: schema.origin, counts};
  }
  if (!saved) return {status: 'unavailable', attempted: false};
  return {...requestDetails(saved), origin: 'live', counts};
}

function requestCounts() {
  return {attempted: 0, succeeded: 0, failed: 0, suppressed: 0, fallback: 0, byFailure: {}};
}

function countRequest(counts, transportFailures, result) {
  const {status, liveStatus, origin, attempted, reason, failureKind, http} = result;
  // A restored snapshot can follow a failed, suppressed or skipped request.
  // Missing or unusable cached metadata does not count as a restoration.
  if (origin === 'fallback' && status === 'reused') counts.fallback++;
  const outcome = liveStatus ?? status;
  if (outcome === 'suppressed') counts.suppressed++;
  if (!attempted) return;
  counts.attempted++;
  if (outcome === 'ok') {
    counts.succeeded++;
    return;
  }
  counts.failed++;
  // Keep the previous combined transport totals. Retry-After alone is
  // insufficient to classify a response as HTTP 429.
  const kind = http === 429 ? 'http429' : reason === 'transport' ? failureKind : undefined;
  if (kind) transportFailures[kind] = (transportFailures[kind] ?? 0) + 1;
  const category = kind && kind !== 'other' ? kind :
    reason === 'graphql' || reason === 'protocol' ? reason :
    http >= 300 ? 'http' : 'other';
  counts.byFailure[category] = (counts.byFailure[category] ?? 0) + 1;
}

function execute(command, args, env) {
  const result = spawnSync(command, args, {stdio: 'inherit', env: {...process.env, ...env}});
  if (result.error) throw result.error;
  return result.status === 0;
}

// Run each batch once. Only local analysis can be repeated to isolate a
// changed constructor or getter. Never restart a batch of HTTP requests.
function run({rows, checks}, replay, fallback, exec = execute) {
  if (fs.readdirSync('cache').length || fs.existsSync('limited-hosts')) {
    throw new Error('Public checks require a fresh output cache and host list');
  }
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
  const responses = new Set();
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
    if (!replay) r.raw = requestDetails(read(id, 'raw')) ?? failed;
    if (schema) {
      for (const stage of ['schema', 'metadata']) {
        r[stage] = {...results[schema][stage], source: schema, attempted: false};
      }
    } else {
      r.schema = requestDetails(read(id, 'introspection')) ??
        (r.raw.status === 'ok' ? failed : skipped);
      if (r.schema.status === 'ok') {
        r.schema = {...r.schema, origin: 'live'};
      } else if (restore) {
        try {
          restore(c, '.intro');
          r.schema = replay ? {status: 'reused', origin: 'replay', attempted: false} :
            {...r.schema, liveStatus: r.schema.status, status: 'reused', origin: 'fallback'};
          console.log('Reusing schema snapshot', id);
        } catch {
          const cacheError = 'Could not restore a matching schema';
          console.error(id, cacheError);
          r.schema = {...r.schema, ...(!replay && {liveStatus: r.schema.status}),
            status: 'failed', cacheError};
        }
      }
      r.metadata = metadata(id, r.schema);
    }
    if (replay) {
      try {
        restore(c, '.typed');
        responses.add(id);
      } catch {
        const cacheError = 'Could not restore a matching response';
        console.error(id, cacheError);
        r.typed = {status: 'failed', attempted: false, cacheError};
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
      ? responses.has(id) : results[id].raw.status === 'ok');
    if (!batch.length) continue;
    writeChecks(batch);
    command('dart', ['run', 'bin/' + stage + '.dart'], {STAGE: stage, REPLAY: offline ? '1' : '0'});
    for (const {id} of batch) {
      const result = requestDetails(read(id, stage)) ?? {...failed};
      results[id][stage] = result;
      if (offline) {
        result.origin = replay ? 'replay' : 'live';
      } else if (result.status === 'ok') {
        // A leftover file alone is never evidence of a fresh typed response.
        if (result.attempted && fs.existsSync('cache/' + id + '.typed')) {
          result.origin = 'live';
          responses.add(id);
        } else {
          results[id][stage] = {...result, status: 'failed', reason: 'Missing fresh typed response'};
        }
      }
    }
  }

  console.log(replay ? 'Offline replay results' : 'Live results');
  const summary = {};
  const transportFailures = {};
  const requests = {required: requestCounts(), optionalMetadata: requestCounts()};
  for (const stage of stages) {
    const counts = {};
    for (const {id, schema} of rows) {
      if (schema && (stage === 'schema' || stage === 'metadata')) continue;
      const result = results[id][stage];
      const {status} = result;
      counts[status] = (counts[status] ?? 0) + 1;
      if (!replay && ['raw', 'schema', 'metadata', 'typed'].includes(stage)) {
        countRequest(stage === 'metadata' ? requests.optionalMetadata : requests.required,
          transportFailures, result);
      }
    }
    summary[stage] = counts;
    console.log(stage, counts);
  }
  summary.requests = requests;
  console.log('requests', requests);
  if (Object.keys(transportFailures).length) {
    summary.transportFailures = transportFailures;
    console.log('transportFailures', transportFailures);
  }
  const ok = !failures.length && stages.every(stage => {
    if (stage === 'metadata' || (stage === 'raw' && replay)) return true;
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
