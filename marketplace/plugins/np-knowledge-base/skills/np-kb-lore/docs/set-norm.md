# `set_norm` — the exact contract

`set_norm` belongs to the `np-catalog` MCP and is not available here (needs CLI: `set_norm`).
This page keeps the payload: a curator registers it, or you put it in the `text` of
`np_kb_propose suggest {target_kind: "org", target_ref: <owner>}` (confirm with the user first;
`np_kb_propose` exists only on a server with the knowledge toolset and proposals enabled).

```json
{"owner": "org" | "<account|namespace>" | "<nrn>",
 "key": "stable-kebab-identity",
 "nature": "norm" | "knowledge" | "instruction",
 "applies_to": { "kinds": ["app"], "uses_lib": "np-api-js", "slug_prefix": "svc:postgres", "has_facet": "endpoint-authz" },
 "title": "one sentence", "body": "prose with file:line evidence, English",
 "checks": ["norm only: machine-checkable statements"]}
```

- `owner` = **where it is defined** and how far it reaches (the hierarchy is implicit: namespace lore never touches another account). Pick the level by the REAL scope of the fact, not by where you discovered it.
- Same `owner` + `key` = versioned upsert (history of 10 kept). There is no delete: retract beats delete; if really needed it is a curator operation.
- Every piece of lore IS a component: the page `lore:<key>` (kind `lore`) is created and synced automatically; suggestions point at it (`target_kind: "component"`, `target_ref: "lore:<key>"`). Long detail goes afterwards with `upsert_doc` (needs CLI: np-catalog MCP; here, a `doc` suggestion). In `np_kb_read list {view: "hierarchy"}`: `§` = norm, `◆` = knowledge, `▶` = instruction.
- Reading: `np_kb_read {op: "get", ref: <component>, include: ["norms"]}` (norms and knowledge resolved through the chain, plus the applicable instructions), `np_kb_read {op: "list", view: "lore"}`, `deploy_checklist` via `include` (only norms gate deploys).

## The `applies_to` selector — CLOSED dimensions

| Dimension | Example | Semantics |
|---|---|---|
| `kinds` | `["app", "service"]` | by component type |
| `uses_lib` | `"np-api-js"` | only components with an edge to that library |
| `slug_prefix` | `"svc:postgres"` | one family by identity |
| `has_facet` | `"endpoint-authz"` | only components carrying that facet |

All dimensions are AND, always within the owner's hierarchy. Without `applies_to` the lore applies
to the owner's whole level. If the set is "the consumers of X" and no dimension captures it:
record the fact as a facet on provider X (findable with `np_kb_read graph {ref: X}`) and, if
projection is warranted, request the new dimension as a suggestion.

## After registering: make the catalog incorporate it

Lore is projected at query time; the books, facets and findings of the affected apps do not
change until a re-analysis runs. Use a **focus** (see `skills/np-kb-extend`): the workflow
`catalog-refocus` (`wf_xkhqycojQ-bd`) with `focus_kind: lore`, `focus_refs: <key>`, an `intent`
such as "The org adopted the norm <key>; check whether each application follows it and record
violations as findings", `applications` empty for every app with a book. The scope is mechanical
(the book claims sharing terms with the lore text, their subsystems first); ≈ 3 min and ~1.2M
agent tokens per app, against 10–15 min and 6–8M for a deep-dive.

Launching it: `np_create {entity: "workflows/definitions/execute", params: {id: "wf_xkhqycojQ-bd"}, body: {…}}`
if that workflow is reachable with this token (a write; confirm with the user: it costs
agent tokens). `np_describe {entity: "workflows/definitions/execute", include_body_schema: true}`
gives the body shape; follow `skills/np-kb-extend` for the inputs. Otherwise needs CLI: the
np-catalog MCP's focus run; hand the parameters above to whoever can launch it.
