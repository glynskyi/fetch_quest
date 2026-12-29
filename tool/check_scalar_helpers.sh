#!/usr/bin/env bash
# Run the documented multi-manifest workflow in a standalone consumer.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
consumer=$(mktemp -d)
trap 'rm -rf "$consumer"' EXIT
cd "$consumer"
mkdir -p tool lib/{shared,books,orders}
cp "$root"/example/scalar_{annotations,baseline}.dart tool/
cat > pubspec.yaml <<YAML
name: scalar_helper_check
publish_to: none
environment:
  sdk: ^3.14.0
dev_dependencies:
  fetch_quest:
    path: '$(printf '%s' "$root" | sed "s/'/''/g")'
  lint: 2.14.0
YAML
cat > analysis_options.yaml <<'YAML'
include: package:lint/strict.yaml
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true
YAML
flutter pub get
dart analyze --fatal-infos

cat > lib/shared/schema.graphql <<'GRAPHQL'
scalar Price
type Query { count(price: Price): Int! }
GRAPHQL
cat > lib/shared/scalars.yaml <<'YAML'
scalars:
  Price:
    type: String
    import: price.dart
    fromJsonFunctionName: readPrice
    toJsonFunctionName: writePrice
YAML
for api in books orders; do
  cat > "lib/$api/api.fetch_quest.yaml" <<YAML
schema: lib/shared/schema.graphql
scalars: lib/shared/scalars.yaml
operations: [lib/$api/query.graphql]
YAML
done
echo 'query Books($price: Price) { count(price: $price) }' > lib/books/query.graphql
echo 'query Orders { count }' > lib/orders/query.graphql

# Run the actual Bash from the guide, including its exit-status handling.
awk '
  /^- name: Check shared scalar encoders$/ { step = 1 }
  step && /^  run: \|$/ { body = 1; next }
  body && /^```/ { exit }
  body { sub(/^    /, ""); print }
' "$root/doc/scalar-annotations.md" > annotate.sh
status=0
RUNNER_TEMP="$PWD" bash annotate.sh > commands.txt || status=$?
test "$status" = 1
grep -Eq '"status":[[:space:]]*"scalarRisk"' scalars.*/books.json
grep -Eq '"status":[[:space:]]*"valid"' scalars.*/orders.json
diff -u - commands.txt <<'EXPECTED'
::error file=lib/shared/scalars.yaml,line=2,col=3::Price accepts a null encoder result at 1 position (e.g. Books.$price). Consider rejectNullEncoding: true.
EXPECTED

dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml --audit-scalars --json |
  dart run tool/scalar_baseline.dart > baseline.txt
diff -u - baseline.txt <<'EXPECTED'
Books.$price Price
EXPECTED
