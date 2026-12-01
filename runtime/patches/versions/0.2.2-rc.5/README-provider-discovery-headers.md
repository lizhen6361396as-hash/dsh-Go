# provider-discovery-headers, rc.5 variant

`provider-discovery-headers.diff` was registered as retired for DSH `0.2.2-rc.5` because
rc.5 regenerated the typert model-discovery contract tables, added a
`google-generative-ai` probe branch, and minified `dsh-api-remotes/lib/client.js` onto one
1.1 MB line. The reviewed change itself is unchanged, so this file is the rc.5 form of it;
`patch_file()` picks it only for `--dsh-version 0.2.2-rc.5`, and rc.1 / rc.4 / unversioned
reads keep using the base diff.

## What it restores

Ordinary model discovery accepts optional typed request headers again:

* `LlmModelDiscoveryRequest.headers?: Array<{name, value}>` — omission uses the stored
  profile, `[]` clears it for that one request, a nonempty list replaces it (no merge).
* `llm/discoverModels` normal and strict codecs, in `typert.host.js`,
  `typert.remote-client.js` and the browser Remote assembly, carry the field, and their
  published JSON Schemas keep the generator's `{name, value}` tuple object.
* `llm/discoverModelsWithHeaders` + `remoteDiscoverModelsWithHeaders` — the thin delegate
  a client with an explicit override calls, so an older Host rejects the capability
  instead of silently stripping the field. Documented by the resolver's own signature
  table in both typert faces.
* `dsh-llm-pi-ai`'s probe installs `request.headers` (or the stored profile) and then
  applies upstream `accept`, `anthropic-version`, `x-api-key` / `x-goog-api-key` /
  `authorization` and attribution, which still win. Nothing else in the probe changes:
  same `listingUrl`, same `fetch` call, same cancellation, same error mapping, and a
  rejected header value never appears in a message.

## What had to move for rc.5

* Both typert tables: `sourceLocation` anchors moved +15 (643→658, 555→570, 483→498), so
  the added entry's own location moved the same way (672→687). Diagnostics only.
* `dsh-llm-pi-ai`: the anchor block now quotes the `google-generative-ai` branch that
  rc.5 inserted between the Anthropic and Bearer cases.
* `dsh-api-remotes/lib/client.js`: six `dsh-app:substring` hunks instead of whole-line
  hunks — the headers field in both request codecs, both published JSON Schemas, the
  generated codecs for the new entry, and the entry itself, which is the reviewed
  `llm/discoverModels` entry with the method, implementation, typeSymbol and
  sourceLocation renamed.

## Verification (2026-12-01, offline, no live runtime touched)

* Applies at series position 165 of 229 on the vetted rc.5 android tree; the 13 later
  patches that touch `dsh-llm/lib/index.js` or `dsh-llm-pi-ai/lib/index.js` re-apply on
  top of it (`apply_hunks` uniqueness, no fuzz).
* Reversing the variant on the resulting tree reproduces the vetted
  `stage/opt/dsh` files byte for byte on all nine files, so the tree delta is exactly
  this patch and nothing else.
* `runtime/tests/provider-discovery-headers.test.mjs` with `DSH_PREFIX` at that tree:
  12/12 pass (real codecs, browser assembly, registered pi-ai adapter, loopback HTTP/SSE,
  synthetic values). On the retired rc.5 tree the same test fails 9/12 — the three that
  pass are the stored-profile and inference-precedence cases the variant does not touch.

## Pins still to record (this file changes no pins and no series entry)

`pins.json` still retires the base diff for rc.5, so `patch-dsh` skips it. To land this:

1. drop `retired["0.2.2-rc.5"]["provider-discovery-headers.diff"]`;
2. re-record rc.5 android pins (`--record`) on a clean prefix: besides this patch, the
   thirteen later patches above need new `before`/`after` pins for the two files the
   variant edits, because whole-file pins chain by hash.

Observed at the position-165 state (before → after), for cross-checking the recording:

| file | before | after |
| --- | --- | --- |
| `dsh-llm/lib/index.js` | `e81eb738c3ab…` | `caee9fa6f916…` |
| `dsh-llm/lib/types/index.js` | `8f3aafd49fc2…` | `83e20bcf8bac…` |
| `dsh-llm/lib/types/index.d.ts` | `3e610cc7e379…` | `a7f60d23a1a6…` |
| `dsh-llm/lib/types/types.d.ts` | `456d2f417065…` | `29ea5d2268ee…` |
| `dsh-llm/lib/typert.host.js` | `c4fa1dd96a60…` | `a01a83b0ae43…` |
| `dsh-llm/lib/typert.remote-client.js` | `cfe47dec917e…` | `d1c9129a6b20…` |
| `dsh-llm/lib/typert.remote-client.d.ts` | `d6deeb10ab6d…` | `2d1f5fa5fa35…` |
| `dsh-llm-pi-ai/lib/index.js` | `f7074f639427…` | `d0c17dfc3ddc…` |
| `dsh-api-remotes/lib/client.js` | `6a81888db9a9…` | `9450b47c67a0…` |

(`types.d.ts` and `typert.remote-client.d.ts` land on the same digests rc.1 records for
them, which is the expected sign that the change is version-independent content.)

## Known gap, not fixed here

`dsh-experimental-liveshare`'s `VIEWER_ENDPOINT_CLASSES` classifies every Remote endpoint
for live-share viewers and its comment promises that "a new generated endpoint without a
class fails that compilation". rc.5 ships compiled JS, so `llm/discoverModelsWithHeaders`
is now an endpoint with no class. It is fail-closed — the share policy only grants
`reader-*` keys, so no viewer can be granted it, and the load-time assertion still holds —
but the invariant is broken and the endpoint is absent from the viewer/owner policy
inventory. rc.1 has the same omission; fixing it needs a `"llm/discoverModelsWithHeaders":
"owner-only"` row next to the `llm/discoverModels` row.
