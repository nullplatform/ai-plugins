---
name: np-catalog
description: The nullplatform catalog — building it and reading it. Building — specifications, instances (entities), relations (belongs_to, has_one, has_many, many_to_many), interceptors, events, custom actions, authorization, modeling an org's data as a graph, ingesting repos, docs, runbooks or services into a knowledge base, semantic fields and embeddings. Reading — any question answerable from records already in the catalog — analysing, reporting on, counting, comparing, auditing or explaining deployments, releases, services, applications, incidents or documents. Covers "give me the deployment analysis", "what shipped last month", "what changed across our services", "how many X by Y", "is this field trustworthy". Use it whenever a question could be answered from catalog data, even if the user never says "catalog", never names the API, and only asks for an analysis, summary or report. Also use when a spec change or ingest misbehaves.
mcp:
  status: partial
  ported_from: a9155da
  needs_cli:
    - "catalog specification CRUD (POST/PATCH/DELETE /specifications): no tool; the agent can draft the payload for the user to apply"
    - "catalog instance CRUD, upsert and relation link/unlink (/instances/*): no tool"
    - "typed list queries: filters and operators, sort, offset paging, facets (?facets=), sparse fieldsets (include/exclude): np_kb_read list has none of them"
    - "reading specifications, relation definitions and schema index flags (GET /specifications): np_kb_read cannot show a schema"
    - "interceptors, events, custom actions, execution history (/specifications/:id/interceptors|events, /actions/*): no tool"
    - "catalog data outside the knowledge base (any specification the knowledge base does not model)"
  drop:
    - scripts/catalog-api.sh
---

# np-catalog

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

The **nullplatform catalog**: a schema-driven, multi-tenant metadata system. Types are
**specifications** (JSON Schema + custom keywords), records are **instances** attached to a
specification, links between records are **relations**, and everything is queryable with
filters, facets and search.

## What this server can do

This server has no catalog API tool. The catalog is reachable **only** through the knowledge
toolset, which serves the organization's knowledge base (components, facets, docs, edges):

| Need | Call |
|---|---|
| Find records by meaning or words | `np_kb_read {op: "search", query, limit?}` |
| List records | `np_kb_read {op: "list", view?, kind?, namespace?, application_id?, query?, limit?}` |
| Read one record and its relations | `np_kb_read {op: "get", ref, include?}` |
| Walk relations (blast radius, dependencies) | `np_kb_read {op: "graph", ref, direction?, depth?}` |
| Findings, open questions, filed suggestions | `np_kb_read {op: "items", type, ref?, status?}` |
| Propose a change | `np_kb_propose {op: "suggest", target_kind, target_ref, text}` |

Everything else in this skill (specification and instance CRUD, filters, facets, interceptors,
events, actions) has no tool. Keep the knowledge below to design and review; where a step
would call the catalog API it says `needs CLI: catalog API`. When the step produces a payload
(a spec, an instance body, a handler), draft it and return it for the user to apply; do not
pretend a call was made. Use `np_auth_status` if a `kb_*` call fails with an authentication
error. The tools `np_kb_read` / `np_kb_propose` exist only when the knowledge toolset is on for the
organization, and `np_kb_propose` only with proposals enabled.

## Critical Rules

1. **`PATCH /specifications/:id` merge-patches `schema` (RFC 7386)**: an omitted key PRESERVES
   the stored value, an explicit `null` REMOVES it. To delete a property, relation, action, or
   authorization plane you MUST send `"key": null`. Send the minimal diff, computed against
   the stored spec. (needs CLI: catalog API to read the stored spec and apply the patch.)
2. **Instance payloads are alias-first**: bodies use the **aliases** defined in the spec, not
   internal property keys. User-defined aliases are sacred; only system envelope keys (`id`,
   `tenant_id`, `created_at`, `updated_at`) are snake_case, and even those can be aliased.
3. **Reference by ID, never by slug**: spec slugs and aliases are mutable, IDs are not.
4. **Deletes are soft**: `DELETE` sets `deleted_at`; nothing is hard-deleted.
5. **Two read paths** in the catalog API: `GET` by id is immediately consistent with writes;
   list/facet/search serve from a read index that can lag writes. A just-created instance
   missing from a list: retry, don't re-create. Prose becomes rankable a few seconds later.
6. **Page size ≤ 100** and no total count exists in the catalog API. Here, `np_kb_read list`
   caps at `limit` 500 and reports what it cut under `<field>_omitted`: narrow the call
   (`namespace`, `kind`, `ref`) instead of reasoning over a partial list.
7. **Read the schema, then pick the method.** A spec that declares `index: ["semantic"]` or
   `["fulltext"]` on a field keeps its answers in prose: a question about *what the records
   say* goes through ranking (`np_kb_read search`) with the full information need as a
   natural-language question or content-rich phrase, never a bare keyword. Paging every
   record and reading rows fails **silently**: a confident, plausible, wrong answer.

## Reading the catalog

Choosing the read method wrong is the one failure here that produces no error.

### Orient first

1. `np_kb_read {op: "list", view: "hierarchy"}`: account → namespace → apps, the kind counts,
   the lore titles. Then `np_kb_read {op: "list", namespace: <name>, kind: "app"}`.
2. Schemas and `index` flags are not readable here (needs CLI: catalog API,
   `GET /specifications`). For a knowledge-base record, `np_kb_read {op: "get", ref}` returns its
   facets and docs index, which is what its answers are made of.

### Pick by the question

| Question | Call |
|---|---|
| What is X? | `np_kb_read {op: "get", ref: X}`. A bare page (core and infra often are): `graph {ref: X}`, then `get` two or three consumers with `include: ["doc:book"]` |
| Where does it say…? / find every X | `np_kb_read {op: "search", query: <full question>}`, then `get` the `ref` of the best hits |
| Who uses X / did a change ripple / blast radius | `np_kb_read {op: "graph", ref: X}`, then `depth: 2`; copy paths hop by hop as returned |
| What does X depend on? | `np_kb_read {op: "graph", ref: X, direction: "dependencies", depth: 2}` |
| How many / what distribution | `np_kb_read {op: "list", view: "hierarchy"}` for kind counts; otherwise count the `list` results (respect `_omitted`). Distribution by an arbitrary field: needs CLI: catalog API (facets) |
| Which record has this exact identifier | `np_kb_read {op: "search", query: <identifier>}` then `get` |
| What is known to be wrong in X | `np_kb_read {op: "items", type: "findings", ref: X, status: "open"}` |
| Which rules apply to X, can it deploy | `np_kb_read {op: "get", ref: X, include: ["norms", "deploy_checklist"]}` |
| Filter by a field, sort, page a spec's instances | needs CLI: catalog API (typed list query) |

Facets give the **shape**, ranking gives the **story**, traversal gives the **boundary**. Here
only the last two exist; a question with a *how many* clause over a field `list` does not
expose is a floor at best: say so in the answer.

**Stop when the question is answered.** Verify where being wrong would change the answer:
when a count contradicts something you know, or before acting on it.

### The join: rank → confirm → hydrate

1. **Rank**: `np_kb_read search` with the full need.
2. **Confirm from the hit's snippets, not from rank.** Ranking is recall-oriented: a candidate
   set for a reader to judge, not a filtered result.
3. **Hydrate**: `np_kb_read get {ref, include: [...]}` per confirmed hit for the fields ranking
   does not return.

### Three traps

- **Negation blindness.** Ranking registers topic, not polarity: a record saying *"**No** auth
  or schema changes"* ranks high for *"auth change"*. Decide yes/no questions from a `get`
  of the record, never from rank alone.
- **Paging is not reading.** Skimming rows answers *how many* and silently fails *what
  happened*. If the question is about what the records *say*, rank; don't scroll.
- **A sorted slice is not the population.** Whatever bounded your view (a sort, a filter,
  a first page, a `limit`) bounds your conclusion too: widen it or say what it was.

### Scope a question to one thing (search → graph → get)

For "how does X work **in this app**":

1. Find the anchor: `np_kb_read {op: "search", query: <name>, limit: 1}` (or `get {ref}`); the
   hit carries the `ref`.
2. Bound the context: `np_kb_read {op: "graph", ref, direction: "dependencies", depth: 2}`
   (or `consumers`); the `affected` list is the neighborhood.
3. Ask inside the bound: `np_kb_read get {ref: <node>, include: ["doc:<name>", "facet:<name>"]}`
   for the nodes of interest. Scoping a ranking to a set of ids (`/search` with `id: [...]`)
   has no equivalent: needs CLI: catalog API.

Rank tenant-wide only for discovery questions ("which service does X?").

## Writing to the catalog

- **Knowledge-base changes** (a component, facet, doc or edge is wrong or missing):
  `np_kb_propose {op: "suggest", target_kind: "component"|"facet"|"doc"|"edge"|"org",
  target_ref, text, changeset?}`. `text` is the change and its evidence (≤ 4000 chars, no
  source code). It files an open suggestion for a reviewer and changes no fact. Exists only
  with proposals enabled; **confirm with the user first**, and check
  `np_kb_read {op: "items", type: "suggestions", ref}` that nobody filed the same thing.
  Answer an open question: `np_kb_propose {op: "answer", question_id, answer_kind, ...}` after
  `np_kb_read {op: "items", type: "questions"}`.
- **Create a specification and attach instances**, **wire two specifications together**:
  needs CLI: catalog API. The procedure is the knowledge worth keeping: read
  `docs/specifications.md`; `POST /specifications` with `{name, description, schema}` (slug is
  derived from name); create instances keyed by **aliases**; verify by id, then by list. For
  relations: create the target spec first; declare a relation on each side if both
  directions must be walkable (`belongs_to` on the child, `has_many` on the parent; create
  the child first, then patch the parent); link with `POST /instances/:slug/:id/:relationKey`.
  Draft the payloads for the user and say they were not applied.

## Reference docs

Open with `np_skill_read {name: "np-catalog", path: "docs/<file>"}`. Ported (payload shapes and
rules kept, execution steps marked `needs CLI`):

| Doc | Read when |
|-----|-----------|
| `docs/specifications.md` | Drafting a specification: schema keywords, identity strategies, merge-patch semantics, limits |
| `docs/instances.md` | Drafting instance payloads; the data contract |
| `docs/relations.md` | Declaring relations; the four types behave very differently |
| `docs/search.md` | The filter/sort/facet dialect, and what `np_kb_read` covers of it |
| `docs/semantic-retrieval.md` | Storing prose for retrieval; asking natural-language questions; traversal |
| `docs/automation.md` | Interceptors, events, custom actions |

Served from the original (no shell step; read them for the concepts, the HTTP calls they
show are not available here): `docs/authorization.md` (the `authorization` block: planes,
grants, denials), `docs/organization-knowledge.md` (**read first when designing a catalog or
knowledge base**), `docs/method-selection.md` (read-method costs and diagnostics).

## Troubleshooting (for authored payloads and reported errors)

| Error | Cause | Fix |
|-------|-------|-----|
| `401` / `kb_*` auth error | No session | `np_auth_status` |
| `Field 'x' is not indexed and cannot be filtered` | Filtering on a field without `"index": ["filter"]` | Add the index to the spec schema, or filter on an indexed field |
| `Sort field 'x' is not sortable` | Sorting needs a declared indexed field | Sort on an indexed field or `created_at`/`updated_at` |
| `Operator 'gt' cannot be used with text field` | Numeric operator on a text field | Use string operators (`contains`, `starts_with`, ...) |
| `limit must not exceed 100` | Oversized page | Page with `offset`. A wrapper that counts `results` turns the rejection into `0`, which reads as an empty tenant |
| `409`/`already exists` on spec create | Slug collision (derived from name) | Pick a different name, or patch the existing spec |
| Spec update 400s about a relation target | Relation `target` slug doesn't exist for that tenant | Create the target spec first, or use `targetId`. If the named relation is one the patch never touched (older deployment), re-state every sibling relation with its `target` slug |
| Spec update 400 `... which are different specifications` | Patch carries both `target` and `targetId` naming different specs (usually a slug echoed back after a rename) | Drop the stale `target`, or send `targetId: null` alongside the new slug |
| Instance create 400 `entity ID is required when 'autogenerate' is set to false` | External identity (UUID_V5) missing | Send the identity under the PK's alias (the literal `id` also works) |
| Instance create 400 `id` not allowed | Spec uses auto-generated identity (UUID_V4) | Drop `id` from the payload |
| Relation FK reads back `null` but the link works | Relation alias changed on an older deployment; the backing property keeps the old alias | Compare `schema.relations.<k>.alias` with `schema.properties.<k>.alias`; drop and recreate the relation |
| Just-created instance missing from list | Read index lags writes | Read by id; retry the list |
| Ranking returns 0 hits for prose you know exists | The field is indexed `fulltext`, not `semantic`: no chunks were produced | Declare `index: ["semantic"]` and re-write the instance |
| Ranking returns records that **deny** the property | Negation blindness | Build the candidate set from rank, decide from an indexed scalar or a rationale field per record |
| Traversal returns fewer nodes than a filter on the denormalized label | Those records have a **null** foreign key: the edge was never written | Check both keys before grouping; a disagreement is an ingest bug |
| `403` on cross-type search while one spec reads fine | Cross-type search is a separate permission | Rank within one spec, or get the grants widened. Say so: without cross-type ranking a count is a floor |
| A count came from a response with `truncated: true` | Capped by retrieval depth or node budget | Treat as a floor; narrow the filter or page |
| Spec create 400 `semantic field '/x' declares maxLength N, above the per-field cap` | Semantic fields cap at 32768 characters | Lower `maxLength`, or split the prose across child instances |
| Interceptor 5xx blocks a create/update | A gating interceptor failed with `on_failure: fail` | Inspect the handlers; fix or disable the handler |
| `keyword "actions" value is invalid ... must be object` on spec PATCH | Nulled the LAST item of a keyword map | Null the whole section (`"actions": null`) |
| `schema update contains N breaking change(s)` on spec PATCH | Removing a property or relation destroys stored data/links | Re-send with `"allow_destructive": true` beside `schema` once the loss is intended |
| `Cannot delete specification ... referenced by relation` | Another spec's relation targets it | Remove the referencing relation first (destructive), then delete |
| `Relationship 'x' not found` on a relation URL | Used the relation's alias in the URL | The `:relation` segment is the relation KEY from `schema.relations` |

## Known API gaps (do not fight these)

- **Comma-in-value filters are inexpressible**: `,` is the `IN` separator with no escape.
- **`many_to_many` linking does not resolve external IDs**: pass the internal UUID of the target.
- **Sibling `has_many` relations can mix** when two source specs use the same relation key
  against the same target: use distinct relation key names per source spec.
- **Nulling the last item of a keyword map 400s**: see `docs/specifications.md`.
- **A relation's backing-property alias is set once, at relation creation**; changing
  `relations.<k>.alias` later re-aligns it on current deployments, older ones don't.

Fixed upstream, expect these only on older deployments: a patch touching one relation 400ing
over untouched siblings, `targetId`-only relations rejected at create, and a patch carrying the
spec's own `name` colliding with its own slug.
