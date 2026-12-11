---
name: np-kb-curate
description: "Keep the organizational knowledge base healthy through the knowledge-base tools (`np_kb_read`, `np_kb_propose`): merge duplicate nodes, enrich bare core/infra pages, handle a contradiction with human-curated content, retract or repoint edges, review the suggestions a focus re-analysis files against a curated book, manage the suggestion cycle, delete instances safely, or explain why a DELETE seemed to succeed while the data persists (tombstones, partitions, id conventions). Here curation is done by filing proposals: direct catalog writes are not available."
mcp:
  status: partial
  ported_from: 49672a6
  needs_cli:
    - "direct catalog writes: create_node, upsert_doc, facet writes, repoint_edge, retract_edge (np_kb_propose suggest files a proposal instead)"
    - "catalog instance DELETE (and the GET-both-id-forms check around it)"
    - "closing, applying or rejecting a suggestion (no tool changes a suggestion's status)"
    - "catalog spec changes (declaring new fields)"
    - "choosing the write provenance (curador:<name>, IA, IA:verified)"
  drop:
    - docs/delete-pitfalls.md
---

# np-kb-curate

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Skill to **maintain** the organizational knowledge base. On this server the agent reads the
knowledge base with `np_kb_read` and curates it by filing proposals with `np_kb_propose`
(both exist only when the knowledge toolset is on for the organization; `np_kb_propose`
also needs proposals enabled). **It cannot write a fact itself**: no node, doc, facet or edge
write, no delete, no way to close a suggestion. A reviewer applies what is proposed.
Reading → `np_skill_read {name: "np-kb-navigate"}`; lore → `np_skill_read {name: "np-kb-lore"}`.

## Critical Rules

1. **Curated content is `human:curated`**: the pipeline and the agents NEVER overwrite it. A curator's direct write lands as curated; an overwrite attempt by anyone else is blocked, audited and turned into a suggestion. The proposals filed here carry the user's identity and change nothing until a reviewer accepts them.
2. **Say how you got the fact.** In the proposal `text`, state whether it was verified against the source or inferred from other pages (derived from someone else's analysis = inferred; checked by you against the sources = verified). Never present an inference as verified. `observed:*` and `joined` provenance belong to the pipeline.
3. **Contradiction with curated content → `np_kb_propose suggest`**, carrying the exact statement contradicted, the `file:line` evidence with commit/date, and the proposed wording. Never overwrite.
4. **Never delete knowledge: retract.** A retracted edge stays as `config_status: "refuted"`, a visible tombstone (`get` shows it under `edges_refuted`). Only a `full` deep-dive retracts edges it no longer sees; delta and focus write partial bundles and never retract nor resolve. The agent can only propose a retraction.
5. **Confirm with the user before filing** any `np_kb_propose` call, and check first with `np_kb_read items {type: "suggestions", ref: <component>}` that nobody filed the same thing. `text` is up to 4000 characters, no source code.

## Runbooks

`np_skill_read {name: "np-kb-curate", path: "docs/runbooks.md"}`:

| Task | Section |
|---|---|
| Merge duplicate nodes | § Merging |
| Enrich a bare core/infra node | § Enriching |
| Review a focus book patch on a curated book | § Focus patches on curated books |
| Suggestions (HITL cycle) | § Suggestions |
| Delete instances without losing data | needs CLI: catalog instance DELETE. Propose the removal with `np_kb_propose suggest`; the pitfalls below are what the reviewer must watch for |

## Troubleshooting

Entries about writes describe what a reviewer or a CLI user will meet; the agent only sees their effects in reads.

| Symptom | Cause | Fix |
|---|---|---|
| DELETE returns 404 but the item is still there | two id conventions coexist: `slug~name` and `slug~name~p0` (partitioned content) | the reviewer GETs both forms before and after deleting. Ids with `/` are stored as `~`; `np_kb_read` accepts the readable form |
| Delete refused with the API key | the API key has no delete grant nor spec access | needs a personal token; not something the agent can do |
| Child docs/facets vanished from a page after deleting the component | delete does not cascade; children keep a null FK | before proposing a removal, list what hangs from the component: `np_kb_read get {ref, include: ["facet:<name>", "doc:<name>"]}` and `graph {ref}`, and put it in the proposal |
| A re-added edge does not show up | the retract tombstone wins | the proposal to re-add must ask for an explicit `config_status` |
| A new field is not stored (200, no data) | fields not declared in the spec are dropped silently | ask the reviewer to check with a read after the first write; extending the spec is needs CLI (`np_skill_read {name: "np-catalog"}`) |
| An integrity sweep reports missing items while a run writes | pagination is unstable under concurrent writes | confirm each suspect with a direct `np_kb_read get {ref}` |
| A long document is truncated | content is partitioned into `~pN` instances (32k chars per semantic field); deleting one partition leaves a truncated document | `get` reassembles whatever exists; compare against the expected length before trusting it |
| A focus run "did not patch the book" of an app | the book is `human:curated`: the sink filed a suggestion instead | `np_kb_read items {type: "suggestions", ref: <app>}` → a reviewer applies or rejects it (docs/runbooks.md) |
| A list comes back cut | server cap | `<field>_omitted` says how many were dropped; page with `offset` = the reported `next.offset`, or narrow with `ref` / `status` / `namespace` |
