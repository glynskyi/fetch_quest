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
const ok = {status: 'ok'};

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
      write('cache/' + id + '.' + env.STAGE + '.json', ok);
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
      write('cache/alias.raw.json', {status: 'rate-limited'});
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
  assert.deepEqual(report.summary.raw, {ok: 2, 'rate-limited': 1});
  assert.deepEqual(report.summary.schema, {failed: 1, ok: 1});
  for (const stage of ['compilation', 'typed', 'replay']) {
    assert.deepEqual(report.summary[stage], {skipped: 2, ok: 1});
  }
});
