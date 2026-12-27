#!/usr/bin/env bash
# Run only on request. The live checks read public services and write to a
# separate temporary consumer. No path overrides or changes to the checkout.
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)
cache=
fallback=
only=
while [[ $# -ge 2 && -n $2 ]]; do
  case $1 in
    --replay) cache=$(cd "$2" && pwd) ;;
    --fallback) fallback=$(cd "$2" && pwd) ;;
    --only) only=$2 ;;
    *) break ;;
  esac
  shift 2
done
if [[ $# != 0 || ( -n $cache && -n $fallback ) ]]; then
  echo 'Usage: bash run.sh [--only id1,id2] [--replay CACHE | --fallback CACHE]' >&2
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
node run.cjs "$only" "$cache" "$fallback"
