"""Reproduce the two pinned code generation workflows in an empty package.

Print exit codes and diagnostics for manual review. A failed build alone does
not establish that a generator identified the right GraphQL problem.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

BOOK = """type Query { book(id: ID!): Book }
type Book { id: ID! title: String! summary: String }
"""
ONE = """type Query { find(by: Lookup!): Book }
input Lookup @oneOf { id: ID title: String }
type Book { id: ID! title: String! summary: String }
"""
SUB = BOOK + "type Subscription { edited: Book! }"
VALID = [
    ("alias", BOOK, "query Read($id: ID!) { book(id: $id) { id label: title } }"),
    ("default", BOOK, 'query Read($id: ID = "42") { book(id: $id) { title } }'),
    ("fragment", BOOK, 'query Read($id: ID!, $show: Boolean!) { book(id: $id) { ...Details summary @include(if: $show) } } fragment Details on Book { title }'),
    ("choice", ONE, "query Read($by: Lookup!) { find(by: $by) { title } }"),
    ("subscription", SUB, "subscription Read { edited { title } }"),
    ("dart-main", BOOK, 'query main { book(id: "42") { title } }'),
]
INVALID = [
    ("field", BOOK, 'query Read { book(id: "42") { typo } }'),
    ("missing", BOOK, "query Read { book { title } }"),
    ("nullable", BOOK, "query Read($id: ID) { book(id: $id) { title } }"),
    ("wrong-type", BOOK, "query Read($id: Boolean!) { book(id: $id) { title } }"),
    ("unused", BOOK, 'query Read($unused: ID) { book(id: "42") { title } }'),
    ("argument", BOOK, 'query Read { book(id: "42", extra: true) { title } }'),
    ("alias-clash", BOOK, 'query Read { book(id: "42") { label: title label: summary } }'),
    ("directive", BOOK, 'query Read { book(id: "42") { title @include(if: 1) } }'),
    ("two-choices", ONE, 'query Read { find(by: {id: "42", title: "Test"}) { title } }'),
    ("two-roots", SUB, "subscription Read { first: edited { id } second: edited { title } }"),
]
PUBSPEC = """name: comparison
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  fetch_quest: 1.0.0
  gql: ^1.0.1
dev_dependencies:
  build_runner: 2.16.2+1
  graphql_codegen: 3.0.2
"""
BUILD = """targets:
  $default:
    builders:
      graphql_codegen:
        generate_for: ['lib/*.graphql']
        options:
          assetsPath: 'lib/*.graphql'
"""


def run(root, *args):
    executable = shutil.which(args[0])
    if not executable:
        raise SystemExit(f"Cannot find {args[0]} on PATH")
    result = subprocess.run([executable, *args[1:]], cwd=root, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            env={**os.environ, "NO_COLOR": "1"}, timeout=240)
    print("$", *args, "->", result.returncode)
    if result.returncode or args[-1] == "--version":
        print(result.stdout.strip())
    return result.returncode


def reference():
    """Check all expectations with the GraphQL.js version used by the public suite."""
    cases = [[*row, True] for row in VALID] + [[*row, False] for row in INVALID]
    subprocess.run(["node", "-e", """
const gql = require('graphql');
console.log('GraphQL.js', gql.version);
const cases = JSON.parse(require('node:fs').readFileSync(0, 'utf8'));
for (const [name, schema, document, valid] of cases) {
  const errors = gql.validate(gql.buildSchema(schema), gql.parse(document));
  console.log(name, errors.map(e => e.message));
  if ((errors.length === 0) !== valid) process.exitCode = 1;
}
"""], text=True, input=json.dumps(cases), check=True)


def compare(root, offline, local, baseline):
    run(root, "flutter", "--version")
    run(root, "dart", "--version")
    manifest = PUBSPEC.replace("1.0.0", "0.0.31") if baseline else PUBSPEC
    if local:
        source = json.dumps(str(Path(__file__).resolve().parents[1]))
        manifest += f"\ndependency_overrides:\n  fetch_quest:\n    path: {source}\n"
    (root / "pubspec.yaml").write_text(manifest)
    (root / "build.yaml").write_text(BUILD)
    if run(root, "flutter", "pub", "get", *(["--offline"] if offline else [])):
        raise SystemExit("Package resolution failed")
    lib = root / "lib"
    lib.mkdir()
    for i, (name, schema, document) in enumerate(VALID + INVALID + [VALID[0]]):
        print(f"\n## {i + 1} {name} ({'valid' if (name, schema, document) in VALID else 'invalid'})")
        for old in lib.glob("*.graphql"):
            old.unlink()
        (lib / "schema.graphql").write_text(schema)
        # Unique inputs prevent a previous output from counting as a pass.
        source = f"lib/op{i}.graphql"
        (root / source).write_text(document)
        output = f"lib/fq{i}.dart"
        cli = run(root, "dart", "run", "fetch_quest", "generate",
                  "--schema", "lib/schema.graphql", "--output", output, source)
        builder = run(root, "dart", "run", "build_runner", "build")
        for tool, code, target in [("fetch_quest", cli, output),
                                   ("graphql_codegen", builder, source + ".dart")]:
            status = "failed"
            if code == 0:
                if not (root / target).is_file() or not (root / target).stat().st_size:
                    status = "no-output"
                else:
                    files = [target]
                    if tool == "graphql_codegen" and (lib / "schema.graphql.dart").exists():
                        files.append("lib/schema.graphql.dart")
                    status = ("analyzer-failed" if run(root, "dart", "analyze", *files)
                              else "generated")
            print("RESULT", name, tool, status, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true", help="Use cached packages")
    parser.add_argument("--reference", action="store_true", help="Check corpus with Node + graphql first")
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--local", action="store_true", help="Use this checkout")
    target.add_argument("--baseline", action="store_true", help="Use Fetch Quest 0.0.31")
    options = parser.parse_args()
    if options.reference:
        reference()
    with tempfile.TemporaryDirectory(prefix="fetch-quest-compare-") as work:
        compare(Path(work), options.offline, options.local, options.baseline)
