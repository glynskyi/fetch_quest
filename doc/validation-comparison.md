# Which GraphQL mistakes stop generation?

31 December 2026 · [Reproduction script](../tool/compare_validation.py) · [Running both generators in one app](migration.md#run-both-generators-in-one-build)

A build can produce valid Dart for a GraphQL operation that a server would reject. We checked what happens with **the same 16 documents** in two published workflows, first at generation and then in Dart analysis.

- [Fetch Quest 1.0.0](https://pub.dev/packages/fetch_quest/versions/1.0.0) stopped on all ten invalid inputs. Six of six valid controls generated Dart that passed analysis.
- [graphql_codegen 3.0.2](https://pub.dev/packages/graphql_codegen/versions/3.0.2) stopped on two invalid inputs. All six valid controls generated Dart that passed analysis.

For an existing app, try Fetch Quest as a validation step before considering a client migration. Version 1.0 reserves `main` when assigning Dart names. The operation name sent to the server is unchanged.

## One difference a team can verify

```graphql
type Query { book(id: ID!): Book }
type Book { id: ID! title: String! summary: String }
```

```graphql
query Read { book { title } }
```

The server needs an ID. The Fetch Quest command exited 1 at the `book` selection and reported the missing `id`. The graphql_codegen build and analysis both exited 0. Supplying `book(id: "42")` fixes this request. A separate validator can also catch this error in a graphql_codegen project.

## Results by input

**Rejected** means the command failed and its diagnostic identified the intended GraphQL problem. **Passed** means the command emitted a nonempty operation file and `dart analyze` exited 0 on the generated output. Passing this check does not establish wire behavior or successful execution.

| Input | GraphQL.js | Fetch Quest | graphql_codegen |
| --- | --- | --- | --- |
| Required variable and alias | Valid | Passed | Passed |
| Non-null default on a nullable variable | Valid | Passed | Passed |
| Fragment and conditional selection | Valid | Passed | Passed |
| OneOf input variable | Valid | Passed | Passed |
| Subscription with a single root field | Valid | Passed | Passed |
| Operation named `main` | Valid | Passed | Passed |
| Unknown field | Invalid | Rejected | Rejected |
| Missing required argument | Invalid | Rejected | Passed |
| Nullable variable in a required position | Invalid | Rejected | Passed |
| Boolean variable for an ID | Invalid | Rejected | Passed |
| Unused variable | Invalid | Rejected | Passed |
| Unknown argument | Invalid | Rejected | Rejected |
| Two fields sharing an incompatible alias | Invalid | Rejected | Passed |
| Integer supplied to `@include(if:)` | Invalid | Rejected | Passed |
| Two fields supplied to a OneOf input literal | Invalid | Rejected | Passed |
| Two root response keys in one subscription | Invalid | Rejected | Passed |

### Previous results

| Version | Valid controls with analyzable Dart | Invalid cases rejected |
| --- | --- | --- |
| [0.0.31](https://pub.dev/packages/fetch_quest/versions/0.0.31) | 5/6. [Operation named `main`](stability-review.md#1-a-valid-operation-can-generate-invalid-dart) failed Dart analysis. | 10/10 |
| 1.0.0 | 6/6 | 10/10 |
| graphql_codegen 3.0.2 | 6/6 | 2/10 |

Use `--baseline` for the 0.0.31 run or `--local` to test a checkout.

## Reproduce

From a checkout, use Python 3, Flutter 3.50.4 with Dart 3.14.4 on PATH, and a writable temporary directory. The script creates its own consumer outside the checkout, pins both hosted generators and build_runner 2.16.2+1, and uses no overrides. The first dependency resolution may use the network. Add `--offline` for a primed pub cache.

```sh
python3 tool/compare_validation.py
```

For an independent check, run this POSIX variant with Node and npm. It loads [GraphQL.js 16.15.0](https://www.npmjs.com/package/graphql/v/16.15.0) from a temporary directory, builds the schemas and validates every input before running the Dart commands.

```sh
deps=$(mktemp -d)
npm install --prefix "$deps" --ignore-scripts --no-audit --no-fund graphql@16.15.0
NODE_PATH="$deps/node_modules" python3 tool/compare_validation.py --reference
```

Read the `RESULT` lines alongside the diagnostics. The script records outcomes rather than treating an expected rejection as a script failure. Check any failure for a solver, tooling or unrelated compilation error before counting it. Each case uses a new operation filename, one shared schema path, the Fetch Quest `generate` CLI and the graphql_codegen builder with a scoped input glob. The alias control runs again after the failures to verify recovery and is counted once. The 1.0 comparison uses the independent validator on macOS arm64.

These fixtures deliberately test known validation rules and one known Dart naming failure. They are a small regression suite chosen by Fetch Quest maintainers. The comparison covers the two specified workflows, excluding external linters, additional plugins, server execution, UI bindings, cache behavior and speed. It provides no estimate of overall error rates or [specification coverage](https://spec.graphql.org/September2025/#sec-Validation). Keep these results tied to the exact versions and rerun before updating the comparison.
