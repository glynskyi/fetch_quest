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

# Run the actual Bash from each workflow in the guide.
extract_step() {
  awk -v name="$1" '
    $0 == "- name: " name { step = 1 }
    step && /^  run: \|$/ { body = 1; next }
    body && /^```/ { exit }
    body { sub(/^    /, ""); print }
    END { if (!body) exit 1 }
  ' "$root/doc/scalar-annotations.md"
}
extract_step 'Check shared scalar encoders' > annotate.sh
extract_step 'Compare scalar baselines and annotate shared mappings' > compare.sh

# The first strict failure must survive a successful second validation.
status=0
RUNNER_TEMP="$PWD" bash annotate.sh > commands.txt || status=$?
test "$status" = 1
grep -Eq '"status":[[:space:]]*"scalarRisk"' scalars.*/books.json
grep -Eq '"status":[[:space:]]*"valid"' scalars.*/orders.json
diff -u - commands.txt <<'EXPECTED'
::error file=lib/shared/scalars.yaml,line=2,col=3::Price accepts a null encoder result at 1 position (e.g. Books.$price). Consider rejectNullEncoding: true.
EXPECTED

# Both baselines include Books. Its position appears once in the warning.
cp lib/books/query.graphql lib/orders/query.graphql
echo 'Books.$price Price' > lib/orders/scalar-risks.txt
cp lib/orders/scalar-risks.txt lib/books/scalar-risks.txt
catalog='query Catalog($cost: Price) { count(price: $cost) }'
echo "$catalog" >> lib/books/query.graphql
echo 'Catalog.$cost Price' >> lib/books/scalar-risks.txt
export RUNNER_TEMP="$PWD/runner temp"
mkdir "$RUNNER_TEMP"
cat > warning.txt <<'EXPECTED'
::warning file=lib/shared/scalars.yaml,line=2,col=3::Price accepts a null encoder result at 2 positions (e.g. Books.$price, Catalog.$cost). Consider rejectNullEncoding: true.
EXPECTED
bash compare.sh > commands.txt
diff -u warning.txt commands.txt

# Moving Catalog preserves both the global count and the entire warning.
cp lib/orders/query.graphql lib/books/query.graphql
echo "$catalog" >> lib/orders/query.graphql
status=0
bash compare.sh > commands.txt || status=$?
test "$status" = 1
grep '^::' commands.txt | diff -u warning.txt -
grep -q '^--- lib/books/scalar-risks.txt' commands.txt
grep -q '^--- lib/orders/scalar-risks.txt' commands.txt
grep -Fxq -- '-Catalog.$cost Price' commands.txt
grep -Fxq -- '+Catalog.$cost Price' commands.txt

# Reviewing orders alone must leave the earlier books difference failing.
cp lib/books/scalar-risks.txt lib/orders/scalar-risks.txt
status=0
bash compare.sh > commands.txt || status=$?
test "$status" = 1
grep -Fxq -- '-Catalog.$cost Price' commands.txt
test "$(grep -c '^--- ' commands.txt)" = 1

# A broken second manifest must produce no partial warning or baseline diff.
echo 'query Invalid { missing }' > lib/orders/query.graphql
status=0
bash compare.sh > commands.txt 2> error.txt || status=$?
test "$status" = 1
test ! -s commands.txt
grep -Fq 'Expected a valid version 1 detailed scalar audit.' error.txt
rmdir "$RUNNER_TEMP"
