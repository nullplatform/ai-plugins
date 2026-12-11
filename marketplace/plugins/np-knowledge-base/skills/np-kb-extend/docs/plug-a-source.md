# Plugging an external source into the knowledge base

Four pieces, all org configuration; no code in the pipeline changes. The config entries and
the workflow calls are writes: they need this connection's token to allow them, and each one is
confirmed with the user first.

## 1. The tool: a read-only engine workflow

Any engine workflow with top-level `inputs:` / `outputs:` (`np_skill_read {name: "np-workflow"}`): the agent
calls it by `name` and the bridge executes it as a child execution. Rules: `read_only: true`
is mandatory; secrets live in the tool YAML as `${{ secrets.X }}`; a tool that reads pages of a source declares `resolves:
{scheme, ref_input}` so the verifier can re-read the anchors the agent cites (`docs:<path>#<anchor>`,
`wiki:<page>`, `cmdb:<id>`).

Set a secret: `np_create {entity: "workflows/config", body: {name: "<NAME>", value: "<value>", secret: true, path: "/catalog"}}`.
The value travels through this conversation; say so to the user, who may prefer to set it
themselves outside the chat, and never echo it back (details in `np-workflow`, "Config").

The agent writes the tool YAML and returns it to the user; to publish it, follow `np-workflow`
"Publish" (normalize the YAML, `np_create {entity: "workflows/definitions", body: <definition>}`, alias, activate).
Test it alone first: `np_create {entity: "workflows/definitions/execute", params: {id: "<wf_id>"}, body: {alias: "live", inputs: {query: "…"}}}`, then read the execution with `np_read {entity: "workflows/executions", id}`.

## 2. The declaration: `vars.CATALOG_TOOLS`

A JSON array at the `/catalog` folder, one object per tool. Set it as a plain variable:
`np_create {entity: "workflows/config", body: {name: "CATALOG_TOOLS", value: "<the JSON array as a string>", secret: false, path: "/catalog"}}`.
To change it later, `np_patch {entity: "workflows/config", id: "<cfg_id>", body: {value}}`; find the id with `np_list {entity: "workflows/config", filters: {path: "/catalog"}}`.

```json
{ "name": "docs_search", "workflowId": "wf_…", "alias": "latest", "read_only": true,
  "timeoutMs": 120000, "description": "what it does, inputs, what it returns; used by the agent" }
```

`resolves: {"scheme": "docs", "ref_input": "path"}` on the tool that reads one item by reference.
`fixed_inputs` may carry scope (a space, a tenant), never credentials (a key that looks like a
secret rejects the whole declaration).

## 3. The contract: `vars.CATALOG_CONTRACT`

Set the same way as the declaration (`name: "CATALOG_CONTRACT"`, `path: "/catalog"`).

```json
{ "facets": [{ "name": "documentation", "title": "…", "key": "path", "producers": ["agent"],
               "entry_schema": { "type": "object", "required": ["path", "url", "describes"], "properties": { … } },
               "node": { "kind": "document", "prefix": "doc:", "edge": "documented-by",
                         "title_field": "title", "url_field": "url", "via_field": "sections" } }],
  "finding_categories": ["doc-drift"] }
```

- `entry_schema` (JSON Schema) validates every entry the agent emits; `key` is the identity used to merge entries across runs.
- `node` makes every entry a graph node (`<prefix><key>`, kind) with an edge `<app> <edge> <node>`; `via_field` fills the edge's `via`. That is how documentation pages become `doc:<path>` nodes answerable with `graph {ref: "doc:<path>"}`.
- `finding_categories` closes the categories; an undeclared one falls back to `catalog-findings` with a warning.

## 4. The instruction: lore `nature: instruction`

Written as a curator (`np_skill_read {name: "np-kb-lore"}`): numbered steps naming the tool by its declared
`name`, the facet and the category exactly as the contract declares them, the comparison
criteria and what to do when nothing is found. The agent drafts the text and the user files it as lore; `np_kb_propose` only files suggestions, it does not create lore itself. Verify with `np_kb_read {op: "get", ref: "<app>"}` (the applicable instructions are in the result).

## 5. Run

- Existing books: a **focus** with `kind: tool` (`np_skill_read {name: "np-kb-extend", path: "docs/focus.md"}`), five times cheaper than a deep-dive; over the org with `catalog-refocus`.
- Apps without a book: `catalog-ia-codex` (`wf_BzjGzVJxM6RS`) with `write=true`.
- Cheapest end-to-end test: `catalog-ia-delta` with `write=false` and `deep_dive_ratio=0.9`: uses the tools and the contract, writes a report, touches nothing.

Each is launched as in "Running a workflow" in `SKILL.md`.

## 6. Check the catalog

- `np_kb_read {op: "get", ref: "<component>", include: ["facet:<name>"]}`
- `np_kb_read {op: "graph", ref: "<prefix><key>"}`
- `np_kb_read {op: "items", type: "findings", ref: "<component>"}`, filtered by `categoria`
- `np_kb_read {op: "items", type: "questions", ref: "<component>"}`
