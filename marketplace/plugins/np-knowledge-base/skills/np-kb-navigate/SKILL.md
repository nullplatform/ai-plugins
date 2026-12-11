---
name: np-kb-navigate
description: "Answer questions from the organizational knowledge base (the nullplatform catalog built by the KB pipeline) through the nullplatform MCP (`np_kb_read`, `np_kb_propose`): \"what is X\", \"who uses X\", \"what breaks if X goes down\", \"how does X work\", \"which docs describe X\", \"which apps does this doc page affect\", \"how do I connect to X\", \"what findings does X have\" — and how to behave when a search returns empty, a node looks bare, a list comes back cut, a count contradicts another source, or a fact must be cited with its provenance."
mcp:
  status: ported
  ported_from: 65b18a1
  needs_cli: []
  drop:
    - docs/surfaces.md
---

# np-kb-navigate

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Skill to **read** the organizational knowledge base: the components, facets, docs, edges,
lore and findings the KB pipeline writes into the nullplatform catalog for an organization.

## Critical Rules

1. **Every statement carries its source**: the `file:line` anchor the catalog cites, or the ref (`<component>~<facet>` / `~<doc>`) it came from. No anchor, no claim.
2. **"It is not in the catalog" is a valid answer** — say it explicitly. Literal source code is absent by design: deliver the cataloged summary plus the repo anchor.
3. **Every impact with its edge**: "A depends on / calls / breaks with B" needs the edge (from, `edge_type`, to, `via`). Without an edge it is a hypothesis and you say so.
4. **Graph beats lore when they clash**: lore says how something SHOULD be named; edges say what exists. Report what exists and flag the difference.
5. **Do not fill in what the catalog leaves open**: routes, payloads and mechanisms a tool did not return do not exist for the answer.
6. **After a proposal, do not count on a listing to show it**: the read index lags, so a just-filed suggestion may not appear in `np_kb_read {op: "items", type: "suggestions"}` yet. Don't file it twice.
7. **Never reason over a cut list.** While a result carries `truncated`, page it (`offset: <next.offset>`, or a higher `limit`) before you count or enumerate; if you stop early, say "N of TOTAL shown".
8. **Say how partial the answer can be**: `coverage` on `search`, `list` and `graph`, and `intermediaries` on `graph`. See "Pages, intermediaries, coverage".
9. **Go to the depth the question needs, and say the depth used.** "What breaks if X goes down" is
   not answered at depth 1: follow consumers (`graph` with a higher `depth`, up to 4) until the chain
   ends or the intermediaries stop it, and state "depth N" in the answer.
10. **Never fold listed items into "etc."** List every item, or page through them, and say
    "N of TOTAL shown" if you stop.
11. **Before answering "unresolved", read what the result points to.** Read the book and the
    facets the component lists (`configuration`, `backing-services`, `documentation`) for the
    host, value or instance. Unresolved means not in any of them.
12. **For documentation, list every document the documentation facet names**: the repo's
    own README and other docs, and the wiki pages.
13. **When asked what configuration an app needs, separate the keys it needs to start**
    (no default, read at boot) from the optional ones, and say which are defined on the
    platform.
14. **A list of consumers or dependents always carries its coverage**: how many applications
    the catalog has analysed out of the platform's total (`coverage`). An app missing from the
    list may simply not be analysed.
15. **Answer "who depends on X" from live edges only.** `graph` and `get` leave retired
    (`refuted`) edges out and count them (`retired_omitted`, `edges_retired_omitted`). Pass
    `include: ["retired"]` only for "was X ever a dependency" / "why is this edge gone", and
    keep them apart from the live ones. The retired count is **per call**, over the edges that
    call read (a deeper `graph` sums the retired edges at every hop, so it grows with `depth`):
    never compare counts across calls, nor read one as "how many edges this node lost".

The knowledge base is two tools, present only when the deployment turned the knowledge toolset
on for the organization: `np_kb_read` (every read) and `np_kb_propose` (proposals; it exists
only on a server with proposals enabled). Both run with your session. Neither changes a fact in
the catalog. The ops and their params are in
`np_skill_read {name: "np-kb-navigate", path: "docs/np-mcp.md"}`; if a call misses a param the
tool says which one (`"graph needs ref"`), and params the op does not read come back under `ignored`.

## Question → path matrix

| Question | Calls |
|---|---|
| What is X? | `np_kb_read {op: "get", ref: X}`. Bare page (core/infra usually are)? The knowledge lives in the consumers → `{op: "graph", ref: X}` → `{op: "get", ref: <consumer>, include: ["doc:book"]}` for the 2-3 main ones |
| Who uses X / what breaks if it goes down? | `{op: "graph", ref: X}` (direct, with evidence), then deeper (`depth: 2`, 3, …) until the chain ends or intermediaries stop it, and say the depth used (rule 9). Copy the paths hop by hop; name the `intermediaries`; page until `truncated` is gone; state `coverage` |
| What does X depend on? | `{op: "graph", ref: X, direction: "dependencies", depth: 2}` |
| Exploratory / "where does it say…?" | `{op: "search", query}`; each hit carries the exact `ref` to read with `get` |
| How do I approach this change or bug? | no single call: `search` → `get {ref, include: ["norms"]}` → `graph` |
| Which rules apply to X? Can it deploy? | `{op: "get", ref: X, include: ["norms", "deploy_checklist"]}` (org → account → namespace → app chain resolved) |
| Which investigation instructions apply to X? | `{op: "get", ref: X}`: the applicable knowledge and instructions come with the component as `{key, title, summary, page}`; full bodies with `include: ["lore"]`, or one at a time with `{op: "get", ref: "lore:<key>"}` |
| Which nodes (or entries inside a facet) have a facet field with value V? | `{op: "list", view: "facet", facet: <name>, where: [{path, op, value}], fields?}`: one call reads every instance; don't `get` node after node. Read `result.scanned` (`complete`, `note`, `parse_failures`) before answering; see "Filtering by a facet field" in `docs/np-mcp.md` |
| Org overview | `{op: "list", view: "hierarchy"}`, then `{op: "list", namespace: <name>, kind: "app"}`; APIs and libraries with their consumers: `{op: "list", view: "apis"}` / `"libs"` |
| Which app is platform application 123? | `{op: "list", application_id: "123"}` or `{op: "get", ref: "application:123"}` |
| Who consumes X and with which operation? | `{op: "graph", ref: X}`: every edge carries `via` (`GET /user/{id}`, `publish <queue>`). No `via` = "operation not recorded", never inferred |
| How do I connect to X? | `{op: "get", ref: X, include: ["doc:book"]}` → section "How to connect to this app"; older books: `include: ["facet:endpoint-authz"]` (+ `runs-on-scope` in the component) |
| Which findings does X have? | `{op: "items", type: "findings", ref: X, status: "open"}` — every finding carries `category` (`catalog-findings`, `doc-drift`, or a category the org declared), `severity`, `evidence`; check `complete` |
| What is the organization being asked? | `{op: "items", type: "questions"}` (sorted by priority); to propose an answer, `np_kb_propose {op: "answer", …}` |
| Which documentation pages describe X? | `{op: "get", ref: X, include: ["facet:documentation"]}` (per page: `path`, `url`, `sections`, `describes`, `provenance`) or `edges_out` of type `documented-by` |
| Which apps does this documentation page affect? | the page is a node `doc:<path>`: `{op: "graph", ref: "doc:<path>"}` → apps with `documented-by` and the cited sections in `via` |
| What does the doc say that the code does not do? | `{op: "items", type: "findings", ref: X}`, keep those with `category: doc-drift`: two anchors each, the file and `docs:<path>#<section>` |

Docs to open, in order: `overview` → `book` (source of truth) → `runbook` (on-call) → `risks` / `architecture` / `operations`.

## Pages, intermediaries, coverage

- **Pages**: every list (edges of `get`, consumers and hops of `graph`, `list` and `items`, `search` hits) comes in pages. `truncated: {<list>: {shown, total, next: {offset}}}` means more remain. `result.listing_capped: true` is different: the catalog's own listing hit its cap, so even the full list is not the total; say so.
- **Response shape**: `np_kb_read` answers `{op, coverage?, truncated?, ignored?, result}`, metadata before the result. On a paged op `truncated` is always present: `{}` means every list is complete. Every `graph` row is `{depth, from, to, edge, via, evidence, provenance}`: `from` calls or depends on `to`.
- **Intermediaries**: a gateway, proxy or bus in front of backends (outgoing `proxies-to` edges, or an org rule). `graph` lists it in `affected` but does not walk past it; it reports `intermediaries: [{node, depth, behind, behind_truncated}]`, the same shape at every depth, where `behind` counts the live callers (or routes) behind it. Its callers depend on it for everything it fronts, not on X. Pass `through_intermediaries: true` only for "everything behind that gateway", and say the result is then over-inclusive.
- **`state` on `get`**: every answer carries it. `analysed` / `bare` are nodes. `not_analysed`: the platform has the application (`platform` gives id, name, slug, status) but the catalog has no node or a bare one: say "exists, not analysed yet", never "does not exist". `not_in_platform`: no node and no such application in this organization. `not_in_catalog`: no node and the platform was not asked (the ref was a name, or `platform_lookup: "unavailable"`): ask with `application:<id>` to tell absent from not analysed.
- **Facet filter** (`list` `view: "facet"`): if `result.scanned.complete` is false, say the answer may be partial and quote the `note`. `limit`/`offset` page the matches, not the scan. The read comes from the index, so facets written moments ago may be missing.
- **Coverage**: `coverage: {analysed_applications, platform_applications, ratio, results_from}`. A consumer never analysed is absent, not "not a consumer". With `ratio` below 1, answer "who depends on X" with the caveat ("17 consumers among the 648 of 3,652 applications analysed"). A null count is in `unavailable`: say you could not tell.

## Reference

- `np_skill_read {name: "np-kb-navigate", path: "docs/model.md"}` — the catalog model in 15 lines: components, facets, docs, edges, lore, provenance ladder, partitions, ids. It names the `np-catalog` tools; here read `get_facet` / `get_doc` / `get_component` as `np_kb_read get` with `include`, and `get_hierarchy` as `list {view: "hierarchy"}`. To confirm which organization you are in, `np_auth_status` and the hierarchy.
- `np_skill_read {name: "np-kb-navigate", path: "docs/np-mcp.md"}` — every op with the params it needs, the ranges, what it returns, and the question → op matrix
- `np_skill_read {name: "np-kb-navigate", path: "docs/external-sources.md"}` — documentation pages as nodes, `doc-drift` findings, "if I touch this file which docs do I review"
- `np_skill_read {name: "np-kb-navigate", path: "docs/answering-rules.md"}` — the fifteen rules the KB benchmark scores against (invention counts worse than absence); same tool-name mapping as `model.md`

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `search` returns nothing | embeddings miss; absence is not proven | `get` with `include: ["facet:…"]` / `["doc:…"]` on a component you know mentions it before concluding |
| `get` page is empty for a core/infra | knowledge lives in the consumers | `graph` → `get` the consumers' facets and book |
| `get` of `doc:<path>` shows `edges_in: []` | slug with `/` (mangled to `~`) | use `graph {ref: "doc:<path>"}` |
| Two sections of a book carry different dates | one came from a **focus** re-analysis (section patch); `recent-changes` records it | expected; the rest of the book was untouched by that run |
| A count in prose disagrees with the edges | written at different times (`IA:deep` doc vs `joined` edges) | report both with source and provenance; `joined` / `observed` edges are the live data |
| A list looks short, or `truncated` is present | the result is a page | call again with `offset: <next.offset>` until `truncated` is gone |
| `np_kb_read` answers `"<op> needs <param>"` or lists `ignored` params | the op's params differ from what was sent | read the op's row in `docs/np-mcp.md`; the error names the missing param |
| No `np_kb_read` in the tools list | the toolset is off for this organization, or the session has no organization | ask the admin to enable it |
| The same name is a channel, a vendor and a database | homonyms | confirm `kind` and context before asserting identity |
