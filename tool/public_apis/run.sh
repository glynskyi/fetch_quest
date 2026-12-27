#!/usr/bin/env bash
# Run only on request. The live checks read public services and write to a
# separate temporary consumer. No path overrides or changes to the checkout.
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)
cache=
only=
while [[ $# -ge 2 && -n $2 ]]; do
  case $1 in
    --replay) cache=$(cd "$2" && pwd) ;;
    --only) only=$2 ;;
    *) break ;;
  esac
  shift 2
done
if [[ $# != 0 ]]; then
  echo 'Usage: bash run.sh [--only id1,id2] [--replay /path/to/previous/cache]' >&2
  exit 2
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/fetch-quest-public.XXXXXXXX")
echo "Consumer workspace $work"
cd "$work"
mkdir bin cache lib
cp "$src"/*.dart bin/
cp "$src"/*.cjs "$src/cases.json" .
cp "$src/pubspec.yaml.in" pubspec.yaml
cp "$src/../../analysis_options.yaml" analysis_options.yaml
cp "$src/typed.dart.in" .

if [[ -n $cache ]]; then
  flutter pub get --offline
  export npm_config_offline=true
else
  flutter pub get
fi
echo '{"private":true}' > package.json
npm install --ignore-scripts --no-audit --no-fund --save-exact graphql@16.15.0
node --test ./*.test.cjs
node prepare.cjs "$only" "$cache"

if [[ -z $cache ]]; then
  node -e "console.log(require('graphql').getIntrospectionQuery())" > introspection.graphql
  dart run bin/raw.dart
  dart run bin/metadata.dart
fi

node reference.cjs
dart run bin/compare.dart
dart run bin/generate.dart
dart run build_runner build
dart run build_runner build --only-check
for file in lib/*/api.fetch_quest.yaml; do
  id=$(basename "$(dirname "$file")")
  cmp "cache/$id.expected" "lib/$id/api.fetch_quest.dart"
  dart run fetch_quest generate --config "$file" --check
done
dart analyze --fatal-infos
echo 'Checking generated operations with unknown enum rejection'
if [[ -n $cache ]]; then
  REPLAY=1 dart run bin/typed.dart
else
  REPLAY=0 dart run bin/typed.dart
fi
echo 'Replaying the same responses with unknown enum preservation'
REPLAY=1 dart run bin/replay.dart
