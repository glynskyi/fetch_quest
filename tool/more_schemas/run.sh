#!/usr/bin/env bash
# Run from a checkout. Only --download may fetch public SDL files.
set -euo pipefail

usage() {
  echo 'Usage: bash tool/more_schemas/run.sh (--download | --offline) CACHE [--hosted VERSION]' >&2
  exit 2
}
if [[ $# != 2 && $# != 4 ]]; then usage; fi
if [[ ( $1 != --download && $1 != --offline ) || -z $2 ]]; then usage; fi
if [[ $# == 4 && ( $3 != --hosted || ! $4 =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?$ ) ]]; then usage; fi
src=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$src/../.." && pwd)
if [[ $1 == --download ]]; then mkdir -p -- "$2"; fi
cache=$(cd -- "$2" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/fetch-quest-schemas.XXXXXXXX")
echo "Consumer workspace $work"
cd "$work"
cp "$src/compiler.dart" "$src/exercise.dart.in" .
export FETCH_QUEST_SOURCE="$root" FETCH_QUEST_HOSTED="${4:-}"
node -e 'console.log(JSON.stringify({
  name: "fetch_quest_more_checks", publish_to: "none",
  environment: {sdk: "^3.14.0"},
  dependencies: {fetch_quest: process.env.FETCH_QUEST_HOSTED || {path: process.env.FETCH_QUEST_SOURCE}},
}))' > pubspec.yaml
if [[ $1 == --offline ]]; then
  flutter pub get --offline
  export npm_config_offline=true
else
  flutter pub get
fi
if [[ -n "$FETCH_QUEST_HOSTED" ]]; then
  node - <<'JS'
const assert = require('node:assert/strict');
const fs = require('node:fs');
const block = fs.readFileSync('pubspec.lock', 'utf8').replaceAll('\r', '')
  .split('\n  fetch_quest:\n')[1].split(/\n  \S/)[0];
assert.match(block, /source: hosted/);
assert.match(block, /url: "https:\/\/pub.dev"/);
assert.equal(block.match(/version: "([^"]+)"/)[1], process.env.FETCH_QUEST_HOSTED);
const pkg = require('./.dart_tool/package_config.json').packages.find(p => p.name === 'fetch_quest');
assert(pkg.rootUri.replace(/\/$/, '').endsWith('/hosted/pub.dev/fetch_quest-' + process.env.FETCH_QUEST_HOSTED));
console.log('Verified hosted core', process.env.FETCH_QUEST_HOSTED, block.match(/sha256: "?(\w{64})/)[1]);
JS
fi
echo '{"private":true}' > package.json
npm install --ignore-scripts --no-audit --no-fund --save-exact graphql@16.15.0
export NODE_PATH="$work/node_modules"
node --test "$src/reference.test.cjs"
node "$src/reference.cjs" "$1" "$cache"
dart --packages=.dart_tool/package_config.json compiler.dart
dart format --output=none --set-exit-if-changed compiler.dart exercise.dart lib
dart analyze --fatal-infos
dart --packages=.dart_tool/package_config.json exercise.dart
node "$src/reference.cjs" --wire
