const fs = require('node:fs');
const path = require('node:path');
const {isDeepStrictEqual} = require('node:util');
const g = require('graphql');

// Validate the entire registry before contacting any API. The typed calls
// are checked-in Dart, so compilation checks real constructors and getters.
function select(cases, template, only) {
  const sources = new Map();
  const checks = new Map();
  const ids = new Set();
  for (const c of cases) {
    if (typeof c.id !== 'string' || !/^[a-z][a-z0-9_]*$/.test(c.id) || ids.has(c.id)) {
      throw new Error('Invalid or duplicate ID: ' + c.id);
    }
    ids.add(c.id);
    if (!Array.isArray(c.probe) || !c.probe.length || !c.variables ||
        typeof c.variables !== 'object' || Array.isArray(c.variables)) {
      throw new Error('Expected variables and a scalar probe: ' + c.id);
    }
    for (const header of Object.keys(c.headers ?? {})) {
      if (!['ET-Client-Name', 'graphdb', 'content-type'].includes(header)) {
        throw new Error('Unexpected public API header: ' + c.id);
      }
    }
    const url = new URL(c.url);
    const operations = g.parse(c.query).definitions.filter(d => d.kind === 'OperationDefinition');
    if (url.protocol !== 'https:' || url.username || url.password || url.search ||
        operations.length !== 1 || operations[0].operation !== 'query' ||
        !operations[0].name || !c.query.startsWith('query ') ||
        /^query\s+(\w+)/.exec(c.query)?.[1] !== operations[0].name.value) {
      throw new Error('Expected one named HTTPS query: ' + c.id);
    }
    if (sources.has(url.href)) {
      if (c.schema !== sources.get(url.href)) throw new Error('Missing schema alias: ' + c.id);
    } else {
      if (c.schema != null) throw new Error('Missing source or wrong URL: ' + c.id);
      sources.set(url.href, c.id);
    }
  }
  for (const call of template.trimEnd().split(/\n(?=  await check\()/)) {
    const id = /^  await check\(\s*'([^']+)'/.exec(call)?.[1];
    if (!ids.has(id) || checks.has(id)) throw new Error('Unexpected typed check: ' + id);
    checks.set(id, call);
  }
  for (const id of ids) {
    if (!checks.has(id)) throw new Error('Missing typed check: ' + id);
  }

  const selected = only ? new Set(only.split(',')) : ids;
  for (const id of selected) {
    if (!ids.has(id)) throw new Error('Unknown case: ' + id);
  }
  // An alias needs its source's introspection even in a targeted run.
  for (const c of cases) {
    if (selected.has(c.id) && c.schema) selected.add(c.schema);
  }
  const rows = cases.filter(c => selected.has(c.id));
  const body = rows.map(c => checks.get(c.id)).join('\n');
  const imports = rows.map(c =>
    "import 'package:fetch_quest_public_checks/" + c.id + "/api.fetch_quest.dart' as " + c.id + ";");
  if (body.includes('Optional.')) imports.unshift("import 'package:fetch_quest/fetch_quest.dart';");
  const dart = [
    ...imports, "import 'check.dart';", '', 'Future<void> main() async {', body,
    "  if (pending.isNotEmpty) throw StateError('Missing cases $pending');", '}', '',
  ].join('\n');
  return {rows, dart};
}

// Compare the actual request. Edits to names or documentation are harmless.
function checkCache(rows, previous) {
  const saved = new Map(previous.map(c => [c.id, c]));
  for (const c of rows) {
    const old = saved.get(c.id);
    if (!old || ['schema', 'url', 'headers', 'variables', 'query'].some(
      key => !isDeepStrictEqual(old[key], c[key]))) {
      throw new Error('Missing or changed cached request: ' + c.id);
    }
  }
}

module.exports = {select, checkCache};

if (require.main === module) {
  const [, , only, cache] = process.argv;
  const {rows, dart} = select(require('./cases.json'), fs.readFileSync('typed.dart.in', 'utf8'), only);
  fs.writeFileSync('cases.json', JSON.stringify(rows, null, 2));
  fs.writeFileSync('bin/typed.dart', dart);
  fs.writeFileSync('bin/replay.dart', dart.replaceAll('/api.fetch_quest.dart', '/preserve.dart'));
  if (cache) {
    // Read only data for selected cases. Scripts and generated code always
    // come from the current checkout and the hosted generator.
    const manifest = path.join(cache, 'cases.json');
    // Older runs kept the manifest beside the cache directory.
    const source = fs.existsSync(manifest) ? manifest : path.join(cache, '..', 'cases.json');
    checkCache(rows, JSON.parse(fs.readFileSync(source, 'utf8')));
    for (const {id, schema} of rows) {
      const files = [id + '.typed'];
      if (!schema) {
        files.push(id + '.intro');
        const meta = id + '.metadata.json';
        if (fs.existsSync(path.join(cache, meta))) files.push(meta);
      }
      for (const name of files) fs.copyFileSync(path.join(cache, name), path.join('cache', name));
    }
  }
  fs.copyFileSync('cases.json', 'cache/cases.json');
}
