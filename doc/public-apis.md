# Public GraphQL interoperability

## 500 public schemas checked with Fetch Quest 1.0.4

On 2 January 2027, we verified **500 distinct schema structures** with the
[published package](https://pub.dev/packages/fetch_quest/versions/1.0.4),
Flutter 3.50.4 and Dart 3.14.4. Both suites ran offline.

| Source | Schemas | What passed |
| --- | ---: | --- |
| [Public API snapshots](../tool/public_apis/cases.json) | 100 | All 102 operations compiled and decoded their recorded responses. Two schemas have an extra operation. |
| [Pinned GraphQL schema files](more-schemas.md) | 400 | 800 generated libraries passed analysis, 1,600 typed reads matched synthetic responses and GraphQL.js validated 400 outgoing documents. |

We repeated the 1.0.3 checks after publishing 1.0.4. All 800 generated
libraries and all 400 outgoing documents in the SDL suite were byte-for-byte
identical across the two releases.

The [operation comparison check](more-schemas.md#check-operation-comparisons)
found no false positives on the 502 unchanged operations. Renaming a
conditional field in each of the 400 SDL fixtures reported every removed
response alias. The edits stayed in memory.

The [comparison](../tool/more_schemas/compare_original.cjs) found no duplicate
structures across the two sets. The count measures the size of this fixed
sample. It says nothing about current endpoint availability or how often an
arbitrary schema will work. See the [selection criteria and reproduction steps](more-schemas.md).

## 1.0.0 live results

On 31 December 2026 the [1.0.0 release source](https://github.com/glynskyi/fetch_quest/tree/v1.0.0)
passed all 304 required requests with Flutter 3.50.4 and Dart 3.14.4.
The run used the local release code before upload. We compared the published
archives with the committed files after upload. The
[additional 100 public SDL files](https://github.com/glynskyi/fetch_quest/blob/v1.0.0/doc/more-schemas.md) cover a separate set of
projects. Comparing the combined structural fingerprints found **200 distinct
schemas**.

| Stage | Result |
| --- | --- |
| Raw public reads | 102 of 102 |
| Introspection | 100 of 100 without fallback |
| Generated libraries | 102 of 102 operations compiled under both enum policies |
| Live typed reads | 102 of 102 |
| Replay of those response bodies | 102 of 102 |

Optional metadata succeeded on 68 of 69 attempts. GitLab returned HTTP 200
with a GraphQL error on the optional OneOf query. Its regular schema and
both reads still worked. The runner skipped this optional request for
31 schemas that do not advertise support. These results describe the
[listed operations and schema adjustments](#0018-live-results). They do
not establish full validation coverage or ongoing service availability.

## 0.0.19 compatibility changes

Fetch Quest now sends UTF-8 bytes with `Content-Type: application/json`.
The Genomic Data Commons raw and generated queries both succeeded after
removing the per-service header override. The runner still checks all 100
schemas and keeps the WPGraphQL and Shopify exceptions explicit.

Validation of the separate Thoth snapshot now identifies
`Award.prizeStatement(markupFormat:)` and suggests `JATS_XML` without
quotes. The importer preserves the supplied default. The malformed snapshot
remains outside the 100-schema suite.

## 0.0.18 live results

On 27 December 2026, Fetch Quest ran **102 read-only queries against 100
distinct public GraphQL schemas on 70 hosts**. Each query returned a nonempty
scalar through both the raw client and a generated Dart model. No credentials
were used. These results cover the selected queries and snapshots. They do
not measure support for every field, mutation or subscription.

| Check | Result |
| --- | ---: |
| Raw HTTP 200 responses without GraphQL errors | 102 / 102 |
| Schemas accepted by the default generator | 98 / 100 |
| Schemas accepted after the two adjustments below | 100 / 100 |
| Generated libraries matching across direct generation, CLI and build_runner | 102 / 102 |
| Live typed reads matching the corresponding JSON responses | 102 / 102 |
| Responses decoded again with unknown enum preservation | 102 / 102 |

The [case registry](../tool/public_apis/cases.json) links to the sources and
records the exact endpoints, headers, operations, variables and response
paths. The [Dart checks](../tool/public_apis/typed.dart.in) exercise real
constructors and typed accessors. Examples include an Ensembl genome input,
an ISRIC list of ordering enums, a Dutch heritage catalogue with multilingual
titles and a nested Entur bike station name. Of the 102 queries, 93 use variables.

| Coverage | Schemas | Examples |
| --- | ---: | --- |
| Original suite | 20 | GitLab, PokeAPI, Open Targets, Shopify Mock Shop |
| Developer demos and training | 15 | Sondahub, Apollo Odyssey, ChilliCream |
| Science, transport and open data | 20 | CryoET, Entur, NEON, ISRIC, MIT TIMDEX |
| Media, heritage, education and community services | 16 | TCGdex, Cooper Hewitt, IEEE, ArcGIS Urban, Mobilizon |
| Public network and application indexers | 29 | Sui, Fuel, Decentraland, Nouns, Verax |

The runner checks schema identity before applying workarounds. It sorts
the schema and ignores descriptions and deprecation messages. Two endpoints
with the same structural fingerprint fail the run. Extra union queries for
AniList and Shopify explicitly reuse the original snapshots. Several hosts
serve multiple distinct schemas, including seven Sondahub demos.

### Compatibility findings

- **WPGraphQL and Shopify Mock Shop** still require
  `allow_deprecated_implementations`. Mock Shop also exposes an empty
  `GiftCard` object. The runner validates its exact shape and removes only
  that type and its single lookup in a separate catalog copy. The full
  Shopify schema fails validation. These exceptions are confined to the demos.
- **[Genomic Data Commons](https://docs.gdc.cancer.gov/API/Users_Guide/GraphQL_Examples/)**
  returned HTTP 415 with the client's default JSON media type including a
  charset. Repeating the request with `headers: {'content-type': 'application/json'}`
  succeeded. This run applied that override to this service alone.
- **Introspection metadata varies.** Twenty-two responses omitted the
  `__Type` entry. The runner now checks which optional fields a service
  advertises before requesting metadata. It restored 19 OneOf flags across
  Entur, Open Collective, Mock Shop, the Dutch Dataset Register and Fuel.
  GitLab rejected the optional metadata query. Its OneOf count is unknown.
- **[Thoth](https://api.thoth.pub/)** was screened separately and excluded
  from the 100. Its public query succeeded, but introspection supplied
  `"JATS_XML"` as a quoted string for an enum default. Fetch Quest rejected
  it. GraphQL.js 16.15.0 imported `QueryRoot.titles(markupFormat:)` with
  the default missing. A diagnostic should identify the argument, show the
  quoted literal and explain the expected enum syntax.

The run used hosted `fetch_quest` 0.0.18 and `fetch_quest_builder` 0.0.12
with Flutter 3.50.4, Dart 3.14.4, build_runner 2.17.2, Node.js 26.15.1 and
GraphQL.js 16.15.0. The largest schema was GitLab with 4,974 types excluding
introspection types. Strict Dart analysis and the builder's read-only check
passed. [Run the checks](#reproduce-the-checks) on a subset first.

## 0.0.16 offline comparison

We replayed the same 22 operations with the 13 known OneOf flags restored
before importing the snapshots. Entur and Open Collective now generate with
those constraints intact. Fetch Quest and GraphQL.js both reject the empty
Entur choice. The compatibility flag for WPGraphQL and the explicitly reduced
Shopify catalog remain necessary. GitLab's optional metadata query still has
no usable result.

Using the 0.0.16 compiler and 0.0.10 builder, 18 APIs passed strict generation.
All 22 operations passed after the adjustments. The CLI and builder produced
identical Dart, and both enum modes decoded the captured responses.
The table below records the earlier live baseline.

## 0.0.15 baseline

The original run used hosted core 0.0.15 and builder 0.0.9 with Flutter
3.50.4, Dart 3.14.4, Node.js 26.15.1, GraphQL.js 16.15.0 and build_runner 2.17.2.

On 26 December 2026, Fetch Quest 0.0.15 executed **22 read-only queries across
20 public APIs** without registration, credentials or API keys. Every raw query
returned HTTP 200, no GraphQL errors and a nonempty scalar at the expected path.
The generated clients also passed all 22 queries after the two adjustments
below. No mutations or subscriptions were tested in this run.

**18 of 20** schemas worked with the default generator on SDL printed from
GraphQL.js's default introspection query. That query omits some schema
constraints. Two of those 18 failed a separate check that restored OneOf
metadata. The results describe these operations and snapshots only.

## Results by service

Every row passed live raw and typed execution. The generation column describes
the baseline SDL. The two additional queries exercised unions on AniList and
Shopify. Type counts exclude reserved introspection types and include built-in
scalars present in the schema.

| Public API | Read and feature exercised | Types | Generation |
| --- | --- | ---: | --- |
| [Countries](https://github.com/trevorblades/countries) | Poland, alias, conditional field and named fragment | 15 | Default |
| [Rick and Morty](https://rickandmortyapi.com/documentation/#graphql) | Character origin and nullable nested fields | 17 | Default |
| [Star Wars SWAPI](https://github.com/graphql/swapi-graphql) | Films and pagination metadata | 58 | Default |
| [AniList](https://docs.anilist.co/guide/graphql/) | Media format enum and activity union | 197 | Default |
| [PokéAPI](https://pokeapi.co/graphql) | Ordered Pokémon list and custom numeric scalar | 4,415 | Default |
| [GraphQLZero](https://graphqlzero.almansi.me/) | Post by ID | 48 | Default |
| [RCSB PDB](https://data.rcsb.org/index.html) | Public entry title through a nested object | 328 | Default |
| [Open Targets](https://platform-docs.opentargets.org/data-access/graphql-api) | Public identifier and label | 150 | Default |
| [NASA Earthdata](https://graphql.earthdata.nasa.gov/docs/introduction/getting-started/) | Collection search with a typed input object | 135 | Default |
| [OpenNeuro](https://docs.openneuro.org/api.html) | Public dataset title | 87 | Default |
| [DataCite](https://support.datacite.org/docs/datacite-graphql-api-guide) | Funder by DOI and alternate names | 172 | Default |
| [Digitraffic](https://www.digitraffic.fi/rautatieliikenne/) | Historical trains, date scalar and ordering | 133 | Default |
| [GitLab](https://docs.gitlab.com/api/graphql/) | Public project path | 4,974 | Default |
| [Entur](https://developer.entur.org/pages-journeyplanner-journeyplanner/) | Stop coordinates and name | 150 | Default, 2 OneOf inputs omitted |
| [Open Collective](https://developers.opencollective.com/access) | Account interface by slug | 531 | Default, 8 OneOf inputs omitted |
| [WPGraphQL](https://www.wpgraphql.com/docs/quick-start) | Blog post connection | 524 | Compatibility flag |
| [Shopify Mock Shop](https://shopify.dev/docs/storefronts/headless/mock-shop) | Product catalog and search union | 478 | Reduced SDL and flag, 3 OneOf inputs omitted |
| [Adobe Commerce Venia](https://developer.adobe.com/commerce/webapi/graphql/schema/products/queries/products) | Product interface and SKU | 875 | Default |
| [Disney API](https://disneyapi.dev/docs/) | Filter object and pagination | 8 | Default |
| [D&D 5e SRD](https://docs.dnd5eapi.co/2024/introduction) | Spell, level and nested school | 170 | Default |

## Findings behind 0.0.16

### 1. Preserve and validate OneOf inputs

The baseline introspection operation omitted `__Type.isOneOf`. Ten APIs
advertised the field. A second metadata query succeeded on nine of those and
identified **at least 13 OneOf inputs**. GitLab accepted the standard
introspection operation and the public project read but returned a GraphQL
error for the separate metadata query. Its OneOf count remains unknown.

Restoring only the observed OneOf flags caused Fetch Quest to reject Entur,
Open Collective and Shopify with `OneOf inputs are unsupported.` This also
blocked unrelated queries such as Entur's stop lookup.

The following **offline** Entur example shows the cost of dropping that
metadata. Neither validator flagged the empty choice on the baseline schema.
GraphQL.js rejected it after the OneOf flags were restored.

```graphql
query EmptyVia {
  trip(from: {place: "A"}, to: {place: "B"}, via: [{}]) {
    __typename
  }
}
```

[OneOf input objects](https://spec.graphql.org/September2025/#sec-OneOf-Input-Objects)
require one selected member with a non-null value. A generated choice type
should allow either `visit` or `passThrough` for `TripViaLocationInput`. Test
empty, multiple and explicit-null members offline. Also cover nullable member
variables, invalid field defaults, lists and omission of the outer input.
Recheck unrelated queries with the original constraints present.

### 2. Help users import a faithful schema

All 20 schemas required an external conversion step in this workflow.
Passing the Countries introspection JSON directly to `fetch_quest validate`
produced a parser error at column 2. An actionable message and a local
snapshot importer would remove guesswork. Preserve available OneOf flags,
scalar specification URLs, repeatable directives and input deprecations.
Distinguish unavailable metadata from a confirmed false value. Only 15 APIs
advertised input deprecation metadata and 17 advertised repeatable directive
metadata. A single query requesting every modern field would break older APIs.

### 3. Make compatibility workarounds explicit

- **WPGraphQL** deprecates `AlexToAlexConnectionEdge.cursor` while the interface
  field remains active. Adding `allow_deprecated_implementations: true`
  to the manifest was sufficient. The default check follows the
  [interface implementation rule](https://spec.graphql.org/September2025/#IsValidImplementation()).
  Suggest the existing option in the error message.
- **Shopify Mock Shop** returned a fieldless `GiftCard`. GraphQL.js also
  rejected the original schema. In a separate local copy, the runner removed
  that type and the single `QueryRoot.giftCard` lookup. The remaining
  `MediaPresentation.id` deprecation conflicted with `Node.id`, so the same
  flag was required. Keep this explicit adjustment confined to the demo.
  A schema diagnostic should identify the empty type and its references.
- **SWAPI** returned HTTP 301 at the old Netlify function URL. The canonical
  [GraphQL endpoint](https://swapi-graphql.netlify.app/graphql) worked.
  A redirect-specific diagnostic could suggest checking the endpoint
  without automatically reposting a request or exposing URL parameters.

Two other candidates were excluded during screening. A SpaceX community
endpoint returned an upstream resolver error inside HTTP 200. A Platzi
connection failed before a usable response arrived. Neither failure proves a
Fetch Quest defect. Keep live services optional for CI.

## Reproduce the checks

Use Flutter 3.50.0 or later, Dart 3.14 or later, Node.js 18 or later and npm.
Run from the repository root. Start with a few case IDs. Selecting an alias
such as `anilist_union` also selects its source case for introspection.

```sh
bash tool/public_apis/run.sh --only countries,ensembl,anilist_union
```

Omit `--only` to run all 100 schemas. This sends hundreds of public requests,
including introspection. Prefer replay for repeat runs.

```sh
bash tool/public_apis/run.sh
```

The runner creates a new temporary consumer with `fetch_quest` 1.0.4 and
`fetch_quest_builder` 1.0.0 and prints its path. Review
`tool/public_apis/cases.json` for the endpoints, exact operations, variables,
probe paths and service-specific headers. Public services can change data,
schemas and availability. Run sparingly. The registry permits only named
queries. The runner never retries a request. After HTTP 429 or a
`Retry-After` header, it skips further requests to that host for the rest
of the run.

1. Execute each raw query and download the standard introspection result once
   per API. Check advertised metadata separately.
2. Restore known OneOf flags and check the snapshots and operations with
   GraphQL.js. Preserve the original diagnostics before any workaround.
   Compare the empty choice offline with and without those flags.
3. Generate Dart directly from JSON under both enum policies. Compare the
   default output byte for byte with build_runner for each manifest. Run
   `build_runner build --only-check`, CLI `generate --check` and strict analysis.
4. Execute the generated queries, compare encoded variables with the supplied
   JSON and read a typed field against the **same response bytes**. Decode a
   fresh copy and compare values and hash codes. Replay the same responses with
   enum preservation enabled. No unknown enum was injected.

The runner continues independent cases after an upstream failure. It prints
stage totals and writes `results.json` in the temporary consumer. The report
counts each schema and its optional metadata once. An alias identifies the
original case in `source`. Each operation has separate raw, schema, metadata,
compilation, typed and replay results.
Compilation includes reference validation, generation, builder comparison,
CLI checks and analysis. The typed stage rejects unknown enum values and
the replay stage preserves them. Required failures give a nonzero exit status.

Use `attempted` to see which requests reached the HTTP client. A connection
failure has `attempted: true` even if no HTTP status arrived. A `suppressed`
request has `attempted: false`. Its `suppressedBy` object records the case ID,
stage, HTTP code and whether the original response had a `Retry-After` header.
The `introspection` stage corresponds to the case's `schema` result. A missing
prerequisite leaves dependent checks `skipped`.

Since 0.0.26, `summary.requests.required` covers raw queries, standard
introspection and typed reads. `summary.requests.optionalMetadata` covers
the separate query for advertised introspection fields. An HTTP 200 response
with GraphQL errors on that query counts as an optional failure under
`byFailure.graphql`. The run can still pass. If a metadata
request triggers a host limit, any required reads it suppresses make the
run fail.

Both groups count live requests the same way.

- `attempted` equals `succeeded` plus `failed`. Each failed attempt counts
  once in `byFailure`. HTTP 429 (`http429`) takes precedence, followed by specific
  transport failures such as `timeout`, then `graphql` or `protocol`.
  Remaining HTTP statuses of 300 or higher count as `http`. Other failures
  count as `other`.
- `suppressed` counts requests blocked by an earlier host limit. Checks
  skipped because of missing prerequisites or unsupported metadata add no
  attempts or suppressions.
- `fallback` counts schemas or usable metadata restored in a live run.
  A failed or suppressed schema request still counts in its original
  category after restoration. Missing or unsupported cached metadata adds
  no fallback.

Aliases share the original schema and metadata counts. Each alias has its
own raw and typed reads. Offline replay leaves both groups at zero.

Since 0.0.23, a failed request records a safe `reason` of `transport`,
`graphql`, `protocol` or `other`. Transport failures include `failureKind`
(`timeout`, `socket`, `tls`, `client` or `other`). Look for `requestStage`,
`timeoutPhase` and `http` when available. For example, an HTTP deadline
can report `failureKind: timeout` and `timeoutPhase: http` while a socket
failure reports `failureKind: socket`. Both can occur before a status
arrives. The request diagnostics omit exception and server messages,
URLs, headers and payloads.

When present, `summary.transportFailures` still combines both groups. It
counts each live transport failure once, including a failure followed by a
fallback schema. Schema aliases, suppressed requests and cached results
add no extra failures.

Since 0.0.24, a failed request with `http: 429` counts under `http429` even
when the server sends no `Retry-After` header. The individual result keeps
the client's `failureKind`, which can be `other`. For example, one such
response and one HTTP deadline before a response yield
`{"http429": 1, "timeout": 1}`. The deadline has `timeoutPhase: http` and
no `http` status. A 503 with `Retry-After` suppresses later requests to the
host and stays in its original failure category. The runner records only
header presence as `retryAfter: true`, even for malformed values.

The optional `metadata.counts` fields `oneOf`, `specifiedBy` and `repeatable`
count input objects, scalars and directives with those properties. Zero means
the check found none. An absent field means the count is unknown. A schema
that advertises none of the fields gets `unsupported` without a request.
Older snapshots may have no metadata record, reported as `unavailable`.

To keep testing generated clients during an introspection outage, supply
a previous cache explicitly.

```sh
bash tool/public_apis/run.sh --only countries,ensembl --fallback /path/to/consumer/cache
```

This live run can reuse a matching schema and its metadata. The report marks
the schema as `reused` with `origin: fallback`, retains `liveStatus` and any
HTTP code, and the run still exits nonzero. A fallback cannot override a
host's rate limit. Live runs start with an empty output cache. Only a
successful typed request from this run supplies bytes to the replay stage.
Both response checks then show `origin: live`, and only the typed request
has `attempted: true`.

To rebuild and decode locally, use the cache from a successful run on the
same machine with dependencies still in the Flutter and npm caches.

```sh
bash tool/public_apis/run.sh --replay /path/to/consumer/cache
bash tool/public_apis/run.sh --replay /path/to/consumer/cache --only gdc,nde
```

Replay skips the live requests and marks all restored schemas as `reused`.
Both enum modes decode saved responses with `origin: replay` and
`attempted: false`. Keep the case manifest with the cache.
The runner rejects mismatched requests and responses with GraphQL errors.
For older runs, keep the original `cases.json` beside the cache directory and
select the case IDs present in that run.

Downloaded schemas, responses, dependencies
and generated libraries stay in the temporary consumer. Only the test cases
and scripts live in the repository. See the [release priorities](roadmap.md#ongoing-compatibility-checks).
