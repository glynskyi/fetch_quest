const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const {select} = require('./prepare.cjs');
const run = require('./run.cjs');

const cases = ['first', 'second', 'alias'].map(id => ({
  id, url: 'https://' + (id === 'alias' ? 'first' : id) + '.invalid',
  query: 'query Read { title }', variables: {}, probe: ['title'],
  ...(id === 'alias' ? {schema: 'first'} : {}),
}));
const template = cases.map(({id}) => "  await check('" + id + "', " + id + ".Read());").join('\n');
const selection = select(cases, template);
const write = (file, data) => fs.writeFileSync(file, JSON.stringify(data));
const ok = {status: 'ok', attempted: true, http: 200};
const none = {attempted: 0, succeeded: 0, failed: 0, suppressed: 0, fallback: 0, byFailure: {}};
const timeout = {status: 'failed', attempted: true, reason: 'transport',
  failureKind: 'timeout', requestStage: 'inFlight', timeoutPhase: 'http'};

test.beforeEach(t => {
  const cwd = process.cwd();
  const {log, error} = console;
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'public-test-'));
  t.after(() => {
    Object.assign(console, {log, error});
    process.chdir(cwd);
    fs.rmSync(temp, {recursive: true});
  });
  // Keep the simulated failures out of live runner logs.
  console.log = console.error = () => {};
  process.chdir(temp);
  for (const dir of ['bin', 'cache', 'previous']) fs.mkdirSync(dir);
  write('previous/cases.json', cases);
  for (const {id} of cases) {
    write('previous/' + id + '.typed', {data: {title: 'old'}});
    write('previous/' + id + '.intro', {old: true});
  }
});

function successfulReads() {
  for (const {id, schema} of cases) {
    write('cache/' + id + '.raw.json', ok);
    if (schema) continue;
    write('cache/' + id + '.introspection.json', ok);
    write('cache/' + id + '.intro', {});
  }
}

// Simulate the external tools. A missing case in a batch must not be
// imported by either Dart entry point.
function offline(program, args, env) {
  const [action, file, ...ids] = args;
  if (program === 'node') {
    for (const {id, schema} of cases) {
      if (fs.existsSync('cache/' + (schema ?? id) + '.intro')) {
        write('cache/' + id + '.ref.json', {reference: 'ok'});
      }
    }
  } else if (file === 'bin/generate.dart') {
    for (const id of ids) {
      fs.mkdirSync('lib/' + id, {recursive: true});
      write('cache/' + id + '.gen.json', {preserve: 1});
      write('cache/' + id + '.expected', id);
      write('lib/' + id + '/api.fetch_quest.dart', id);
    }
  } else if (env?.STAGE) {
    const body = fs.readFileSync(file, 'utf8');
    for (const {id} of cases) {
      if (!body.includes("check('" + id + "'")) continue;
      if (env.REPLAY === '0') write('cache/' + id + '.typed', {data: {title: 'new'}});
      write('cache/' + id + '.' + env.STAGE + '.json',
        env.REPLAY === '0' ? ok : {status: 'ok', attempted: false});
    }
  } else if (action === 'run') {
    assert.ok(['bin/compare.dart', 'bin/metadata.dart', 'build_runner', 'fetch_quest'].includes(file));
  }
  return true;
}

test('live failure uses only a matching schema fallback and retains the failure', () => {
  let calls = 0;
  const report = run(selection, '', 'previous', (program, args, env) => {
    if (args[1] !== 'bin/raw.dart') return offline(program, args, env);
    calls++;
    for (const {id} of cases) write('cache/' + id + '.raw.json', ok);
    write('cache/first.introspection.json', {status: 'failed', http: 408});
    write('cache/second.introspection.json', ok);
    write('cache/second.intro', {old: false});
    return false;
  });
  assert.equal(calls, 1);
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.schema, {reused: 1, ok: 1});
  assert.equal(report.results.first.schema.http, 408);
  assert.equal(report.results.first.schema.liveStatus, 'failed');
  assert.equal(report.results.alias.schema.source, 'first');
  assert.match(fs.readFileSync('cache/first.typed', 'utf8'), /new/);
  assert.match(fs.readFileSync('cache/second.intro', 'utf8'), /false/);
  assert.deepEqual(report.summary.replay, {ok: 3});
});

test('transport totals count live attempts once across fallback and aliases', () => {
  const bodyTimeout = {status: 'failed', attempted: true, reason: 'transport',
    failureKind: 'timeout', requestStage: 'response', timeoutPhase: 'http', http: 200};
  const socket = {status: 'failed', attempted: true, reason: 'transport',
    failureKind: 'socket', requestStage: 'inFlight'};
  write('previous/first.metadata.json', {...socket, reason: 'private cached message'});
  const report = run(selection, '', 'previous', (program, args, env) => {
    if (args[1] === 'bin/raw.dart') {
      write('cache/first.raw.json', ok);
      write('cache/first.introspection.json', bodyTimeout);
      write('cache/alias.raw.json', socket);
      write('cache/second.raw.json', ok);
      write('cache/second.introspection.json', ok);
      write('cache/second.intro', {});
      write('cache/second.metadata.json', {...ok, status: 'failed', reason: 'graphql'});
      return false;
    }
    if (env?.STAGE === 'typed') {
      for (const id of ['first', 'second']) write('cache/' + id + '.typed.json', socket);
      return false;
    }
    return offline(program, args, env);
  });
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.transportFailures, {timeout: 1, socket: 3});
  assert.deepEqual(report.summary.requests, {
    required: {...none, attempted: 7, succeeded: 3, failed: 4, fallback: 1,
      byFailure: {timeout: 1, socket: 3}},
    optionalMetadata: {...none, attempted: 1, failed: 1, byFailure: {graphql: 1}},
  });
  assert.deepEqual(report.results.first.schema,
    {...bodyTimeout, status: 'reused', liveStatus: 'failed', origin: 'fallback'});
  assert.equal(report.results.alias.schema.attempted, false);
  assert.deepEqual(report.results.alias.raw, socket);
  assert.equal(report.results.second.metadata.reason, 'graphql');
  assert.doesNotMatch(fs.readFileSync('results.json', 'utf8'), /private|https:/);
});

test('only HTTP 429 counts as http429 when several hosts send Retry-After', () => {
  const failure = {status: 'failed', attempted: true, reason: 'transport',
    failureKind: 'other', requestStage: 'response', retryAfter: true};
  const limited = {...failure, http: 429};
  const report = run(selection, '', '', (program, args, env) => {
    if (args[1] !== 'bin/raw.dart') return offline(program, args, env);
    write('cache/first.raw.json', limited);
    write('cache/alias.raw.json', {status: 'suppressed', attempted: false,
      suppressedBy: {id: 'first', stage: 'raw', http: 429, retryAfter: true}});
    write('cache/second.raw.json', {...failure, http: 503});
    return false;
  });
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.transportFailures, {http429: 1, other: 1});
  assert.deepEqual(report.results.first.raw, limited);
  assert.deepEqual(report.summary.raw, {failed: 2, suppressed: 1});
});

test('missing snapshot skips dependent cases and keeps independent replay results', () => {
  fs.unlinkSync('previous/first.intro');
  const report = run(selection, 'previous', '', offline);
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.raw, {skipped: 3});
  assert.deepEqual(report.summary.schema, {failed: 1, reused: 1});
  for (const stage of ['compilation', 'typed', 'replay']) {
    assert.deepEqual(report.summary[stage], {skipped: 2, ok: 1});
  }
  assert.doesNotMatch(fs.readFileSync('bin/replay.dart', 'utf8'), /first|alias/);
});

test('analysis and response failures stay isolated during replay', () => {
  fs.unlinkSync('previous/alias.typed');
  const report = run(selection, 'previous', '', (program, args, env) => {
    if (args[0] === 'analyze') return !fs.readFileSync('bin/typed.dart', 'utf8').includes('first.Read');
    return offline(program, args, env);
  });
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.compilation, {failed: 1, ok: 2});
  assert.deepEqual(report.summary.typed, {skipped: 1, ok: 1, failed: 1});
  assert.deepEqual(report.summary.replay, {skipped: 2, ok: 1});
});

test('throttled live cases skip dependent work without repeating either HTTP batch', () => {
  const calls = [];
  const report = run(selection, '', '', (program, args, env) => {
    if (args[1] === 'bin/raw.dart') {
      calls.push('raw');
      write('cache/first.raw.json', ok);
      write('cache/first.introspection.json', {status: 'failed', http: 429});
      write('cache/alias.raw.json', {status: 'suppressed', attempted: false,
        suppressedBy: {id: 'first', stage: 'introspection', http: 429, retryAfter: false}});
      write('cache/second.raw.json', ok);
      write('cache/second.introspection.json', ok);
      write('cache/second.intro', {});
      return false;
    }
    if (env?.REPLAY === '0') calls.push(env.STAGE);
    return offline(program, args, env);
  });
  assert.equal(report.ok, false);
  assert.deepEqual(calls, ['raw', 'typed']);
  assert.deepEqual(report.summary.raw, {ok: 2, suppressed: 1});
  assert.equal(report.summary.transportFailures, undefined);
  assert.deepEqual(report.summary.schema, {failed: 1, ok: 1});
  for (const stage of ['compilation', 'typed', 'replay']) {
    assert.deepEqual(report.summary[stage], {skipped: 2, ok: 1});
  }
});

test('metadata failures are optional and aliases count only once', () => {
  const report = run(selection, '', '', (program, args, env) => {
    if (args[1] !== 'bin/raw.dart') return offline(program, args, env);
    successfulReads();
    write('cache/first.metadata.json', {...ok, oneOf: [], repeatable: ['example']});
    write('cache/second.metadata.json', {status: 'failed', attempted: true, http: 502});
    return true;
  });
  assert.equal(report.ok, true);
  assert.deepEqual(report.summary.requests.optionalMetadata,
    {...none, attempted: 2, succeeded: 1, failed: 1, byFailure: {http: 1}});
  assert.deepEqual(report.summary.metadata, {ok: 1, failed: 1});
  assert.deepEqual(report.results.first.metadata,
    {...ok, origin: 'live', counts: {oneOf: 0, repeatable: 1}});
  assert.equal(report.results.second.metadata.http, 502);
  assert.equal(report.results.alias.metadata.source, 'first');
  assert.equal(report.results.alias.metadata.attempted, false);
  assert.equal(report.results.first.typed.origin, 'live');
  assert.equal(report.results.first.replay.origin, 'live');
  assert.equal(report.results.first.replay.attempted, false);
});

test('HTTP 200 metadata errors and timeouts leave every required read successful', () => {
  const report = run(selection, '', '', (program, args, env) => {
    if (args[1] !== 'bin/raw.dart') return offline(program, args, env);
    successfulReads();
    write('cache/first.metadata.json', {...ok, status: 'failed', reason: 'graphql',
      errors: [{message: 'private introspection error'}]});
    write('cache/second.metadata.json', timeout);
    return true;
  });
  assert.equal(report.ok, true);
  assert.deepEqual(report.summary.requests, {
    required: {...none, attempted: 8, succeeded: 8},
    optionalMetadata: {...none, attempted: 2, failed: 2, byFailure: {graphql: 1, timeout: 1}},
  });
  assert.deepEqual(report.summary.transportFailures, {timeout: 1});
  assert.deepEqual(report.results.first.metadata,
    {...ok, status: 'failed', reason: 'graphql', origin: 'live', counts: {}});
  assert.doesNotMatch(fs.readFileSync('results.json', 'utf8'), /private/);
});

test('HTTP 200 required introspection errors survive a successful fallback', () => {
  const report = run(select(cases, template, 'alias'), '', 'previous', (program, args, env) => {
    if (args[1] !== 'bin/raw.dart') return offline(program, args, env);
    write('cache/first.raw.json', ok);
    write('cache/alias.raw.json', ok);
    write('cache/first.introspection.json', {...ok, status: 'failed', reason: 'graphql',
      errors: [{message: 'private introspection error'}]});
    return false;
  });
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.requests, {
    required: {...none, attempted: 5, succeeded: 4, failed: 1, fallback: 1,
      byFailure: {graphql: 1}},
    optionalMetadata: none,
  });
  assert.deepEqual(report.summary.typed, {ok: 2});
  assert.equal(report.summary.transportFailures, undefined);
  assert.doesNotMatch(fs.readFileSync('results.json', 'utf8'), /private/);
});

test('optional throttling counts blocked metadata and required reads separately', () => {
  const sameHost = select(cases.map(c => c.id === 'second'
    ? {...c, url: 'https://first.invalid/other'} : c), template);
  const blocked = {status: 'suppressed', attempted: false,
    suppressedBy: {id: 'first', stage: 'metadata', http: 429, retryAfter: false}};
  const report = run(sameHost, '', '', (program, args, env) => {
    if (args[1] === 'bin/raw.dart') {
      successfulReads();
      return true;
    }
    if (args[1] === 'bin/metadata.dart') {
      write('cache/first.metadata.json', {status: 'failed', attempted: true, http: 429,
        reason: 'transport', failureKind: 'other'});
      write('cache/second.metadata.json', blocked);
      return true;
    }
    if (env?.STAGE === 'typed') {
      for (const {id} of cases) write('cache/' + id + '.typed.json', blocked);
      return false;
    }
    return offline(program, args, env);
  });
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.requests, {
    required: {...none, attempted: 5, succeeded: 5, suppressed: 3},
    optionalMetadata: {...none, attempted: 1, failed: 1, suppressed: 1, byFailure: {http429: 1}},
  });
  assert.deepEqual(report.summary.transportFailures, {http429: 1});
  assert.deepEqual(report.summary.replay, {skipped: 3});
});

test('older replay caches preserve metadata coverage without claiming live attempts', () => {
  write('previous/first.metadata.json', {oneOf: ['Choice'], specifiedBy: []});
  write('previous/second.metadata.json', {unavailable: true});
  const report = run(selection, 'previous', '', offline);
  assert.equal(report.ok, true);
  assert.deepEqual(report.summary.metadata, {reused: 1, unavailable: 1});
  assert.equal(report.summary.transportFailures, undefined);
  assert.deepEqual(report.summary.requests, {required: none, optionalMetadata: none});
  assert.deepEqual(report.results.first.metadata.counts, {oneOf: 1, specifiedBy: 0});
  assert.deepEqual(report.results.second.metadata.counts, {});
  for (const stage of ['schema', 'metadata', 'typed', 'replay']) {
    assert.equal(report.results.first[stage].origin, 'replay');
    assert.equal(report.results.first[stage].attempted, false);
  }
});

test('rejects a stale output cache before running any commands', () => {
  write('cache/first.typed', {data: {title: 'old'}});
  write('cache/first.typed.json', ok);
  assert.throws(() => run(selection, '', '', () => assert.fail()), /fresh output cache/);
});

test('fallback keeps the throttle cause and never replays failed or suppressed reads', () => {
  const cause = {id: 'first', stage: 'introspection', http: 429, retryAfter: false};
  const blocked = {status: 'suppressed', attempted: false, suppressedBy: cause};
  write('previous/first.metadata.json', {...ok, oneOf: ['Choice']});
  const report = run(selection, '', 'previous', (program, args, env) => {
    if (args[1] === 'bin/raw.dart') {
      write('cache/first.raw.json', ok);
      write('cache/first.introspection.json', {status: 'failed', attempted: true, http: 429});
      write('cache/alias.raw.json', blocked);
      write('cache/second.raw.json', ok);
      write('cache/second.introspection.json', ok);
      write('cache/second.intro', {});
      write('cache/second.metadata.json', {status: 'unsupported', attempted: false});
      return false;
    }
    if (env?.STAGE === 'typed') {
      // Model stray files left by a partial batch, even for an excluded case.
      for (const {id} of cases) {
        assert.equal(fs.existsSync('cache/' + id + '.typed'), false);
        fs.copyFileSync('previous/' + id + '.typed', 'cache/' + id + '.typed');
      }
      write('cache/first.typed.json', blocked);
      write('cache/second.typed.json', {status: 'failed', attempted: true, http: 502});
      return false;
    }
    assert.notEqual(env?.STAGE, 'replay');
    return offline(program, args, env);
  });
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.requests, {
    required: {...none, attempted: 5, succeeded: 3, failed: 2, suppressed: 2, fallback: 1,
      byFailure: {http429: 1, http: 1}},
    optionalMetadata: {...none, fallback: 1},
  });
  assert.deepEqual(report.summary.transportFailures, {http429: 1});
  assert.deepEqual(report.summary.typed, {suppressed: 1, failed: 1, skipped: 1});
  assert.deepEqual(report.summary.replay, {skipped: 3});
  assert.deepEqual(report.results.first.typed, blocked);
  assert.deepEqual(report.results.alias.raw, blocked);
  assert.deepEqual(report.results.first.schema, {
    status: 'reused', liveStatus: 'failed', attempted: true, http: 429, origin: 'fallback',
  });
  assert.deepEqual(report.results.first.metadata, {
    status: 'reused', attempted: false, origin: 'fallback', counts: {oneOf: 1},
  });
  assert.deepEqual(report.summary.metadata, {reused: 1, unsupported: 1});
});

test('schema fallback after suppression or a skipped prerequisite adds no attempts', () => {
  const blocked = {status: 'suppressed', attempted: false,
    suppressedBy: {id: 'first', stage: 'raw', http: 200, retryAfter: true}};
  write('previous/first.metadata.json', {...ok, oneOf: []});
  write('previous/second.metadata.json', {status: 'unsupported', attempted: false});
  const report = run(selection, '', 'previous', (program, args, env) => {
    if (args[1] === 'bin/raw.dart') {
      write('cache/first.raw.json', {...ok, retryAfter: true});
      write('cache/first.introspection.json', blocked);
      write('cache/alias.raw.json', blocked);
      write('cache/second.raw.json', timeout);
      return false;
    }
    if (env?.STAGE === 'typed') {
      write('cache/first.typed.json', blocked);
      return false;
    }
    return offline(program, args, env);
  });
  assert.equal(report.ok, false);
  assert.deepEqual(report.summary.requests, {
    required: {...none, attempted: 2, succeeded: 1, failed: 1, suppressed: 3, fallback: 2,
      byFailure: {timeout: 1}},
    optionalMetadata: {...none, fallback: 1},
  });
  assert.equal(report.results.first.schema.liveStatus, 'suppressed');
  assert.equal(report.results.second.schema.liveStatus, 'skipped');
});

test('invalid optional snapshots leave other sources and original files intact', () => {
  fs.writeFileSync('previous/first.metadata.json', '{');
  write('previous/second.metadata.json', {oneOf: []});
  const report = run(selection, 'previous', '', offline);
  assert.equal(report.ok, true);
  assert.deepEqual(report.summary.metadata, {unavailable: 1, reused: 1});
  assert.equal(report.results.first.metadata.attempted, false);
  assert.equal(report.results.alias.metadata.reason, 'Invalid optional metadata');
  assert.equal(report.results.second.metadata.counts.oneOf, 0);
  assert.deepEqual(report.summary.replay, {ok: 3});
  assert.equal(fs.readFileSync('previous/first.metadata.json', 'utf8'), '{');
  assert.equal(fs.existsSync('cache/first.metadata.json'), false);
  assert.equal(fs.readFileSync('cache/first.metadata.json.invalid', 'utf8'), '{');
});
