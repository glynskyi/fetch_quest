#!/usr/bin/env bash
# Run only on request. The live checks read public services and write to a
# separate temporary consumer. No path overrides or changes to the checkout.
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)
cache=
if [[ $# == 2 && $1 == --replay ]]; then
  cache=$(cd "$2" && pwd)
elif [[ $# != 0 ]]; then
  echo 'Usage: bash run.sh [--replay /path/to/previous/cache]' >&2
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
cp "$src/typed.dart.in" bin/typed.dart
sed 's@/api.fetch_quest.dart@/preserve.dart@g' bin/typed.dart > bin/replay.dart

if [[ -n $cache ]]; then
  # Only reuse data. Never execute scripts or generated Dart from the cache.
  cp "$cache"/*.intro "$cache"/*.typed "$cache"/*.metadata.json cache/
  flutter pub get --offline
  export npm_config_offline=true
else
  flutter pub get
fi
echo '{"private":true}' > package.json
npm install --ignore-scripts --no-audit --no-fund --save-exact graphql@16.15.0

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
