---
name: np-kb-lore
description: "Consult cross-cutting organizational knowledge (lore) in the knowledge base — norms (how things SHOULD be), knowledge (how they ARE) and instructions (how to investigate them) — and propose new lore as a suggestion; decide between lore, a facet, an edge or a suggestion; choose the owner level and an applies_to selector; distill norm candidates from aggregate data. Registering lore directly (set_norm) and running a focus re-analysis need the np-catalog MCP or a curator."
mcp:
  status: partial
  ported_from: 49672a6
  needs_cli:
    - "set_norm: register or version lore directly (np_kb_propose only files suggestions)"
    - "upsert_facet / add_edge / upsert_doc: write to the catalog directly"
    - "get_instructions / get_norms / plan_work as standalone calls (read them through np_kb_read get)"
  drop: []
---

# np-kb-lore

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Skill for the **upper ground** of the knowledge base: knowledge that belongs to no particular
component, defined once at a level of the hierarchy and projected downwards.

Here the knowledge base is `np_kb_read` (reads) and `np_kb_propose` (suggestions only; it
cannot change a fact). Ops: see `porting/kb-ops.md`. Both tools exist only when the knowledge
toolset is on for the organization; `np_kb_propose` also needs proposals enabled, and you confirm
with the user before filing.

## Critical Rules

1. **Lore is projected, never copied**: defined once (`owner` = where it is defined and how far it reaches) and shown in `np_kb_read get` of every component it reaches (`include: ["norms", "deploy_checklist"]`), resolved at query time.
2. **Three natures**: `norm` (prescriptive, violation = finding, may carry `checks`), `knowledge` (descriptive), `instruction` (how to investigate: where the docs live, which tool to use, what to compare). **`instruction` only from an actor `curador:<name>` or `product`**; anyone else proposes it with `np_kb_propose suggest`.
3. **Curated lore is never overwritten**: what a `curador:*` defined blocks an agent's update and turns it into a suggestion.
4. **The `applies_to` selector has CLOSED dimensions** (`kinds`, `uses_lib`, `slug_prefix`, `has_facet`, all AND). There is no `slugs` list: inventing one projects the lore to nobody.
5. **Registering lore does not re-analyse anything.** It has to be followed by a **focus** over the affected apps (`catalog-refocus`, `focus_kind: lore`, `focus_refs: <key>`); see "After registering" in `docs/set-norm.md`.
6. **English** for everything entering the catalog.

## Where each thing goes

| The fact is… | Write |
|---|---|
| about ONE component | a **facet** on it, not lore. needs CLI: `upsert_facet` (here: `np_kb_propose suggest {target_kind: "facet", …}`) |
| an observed dependency with point evidence | an **edge**; lore never replaces edges. needs CLI: `add_edge` (here: `suggest {target_kind: "edge", …}`) |
| cross-cutting and descriptive (how it IS) | lore with `nature: "knowledge"` |
| how to investigate (external sources, tools, comparisons) | lore with `nature: "instruction"` (curator/product), else a suggestion |
| cross-cutting and prescriptive (how it SHOULD be) | lore with `nature: "norm"`, with machine-checkable `checks` if any |
| contradicting or impoverishing something `human:curated` | a suggestion pointing at the existing lore: `suggest {target_kind: "component", target_ref: "lore:<key>"}` |

"Lore" rows are written with `set_norm` (needs CLI: the np-catalog MCP, not available here).
From here, file `np_kb_propose suggest {target_kind: "org", target_ref: <owner>, text: <the
`set_norm` payload from docs/set-norm.md and its evidence>}`; a curator registers it.

Before creating or suggesting:
1. `np_kb_read {op: "list", view: "lore"}` (narrow with `kind: "norm"|"knowledge"|"instruction"`, `namespace`) and `np_kb_read {op: "get", ref: "lore:<candidate>"}`: it may already exist with more nuance.
2. `np_kb_read {op: "items", type: "suggestions", ref: <component or lore:<key>>}`: nobody filed it already.

## Reading lore

- What reaches a component: `np_kb_read {op: "get", ref: <component>, include: ["norms", "deploy_checklist"]}`. The page also lists applicable knowledge and instructions. Only norms gate deploys.
- The lore in the org, by level: `np_kb_read {op: "list", view: "hierarchy"}` (`§` = norm, `◆` = knowledge, `▶` = instruction).

## Reference

- `docs/set-norm.md` (ported): the `set_norm` payload, the `applies_to` dimensions, the `lore:<key>` page, versioning, the focus after registering
- `skills/np-kb-lore` `docs/instructions.md` (original, via `np_skill_read {name: "np-kb-lore", path: "docs/instructions.md"}`): instructions vs the org contract, the three trust blocks, writing a good instruction
- `docs/distilling.md` (original, same route): distilling org-level norm candidates from aggregate data, and the approval flow. Where it says "enters via `set_norm`", file a suggestion instead
- Extending and re-analysing the catalog: `skills/np-kb-extend`

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| The norm projects to nobody | `applies_to` uses a dimension that does not exist (`slugs`, `components`) | use `kinds` / `uses_lib` / `slug_prefix` / `has_facet`; or record the fact as a facet on the provider (findable with `np_kb_read graph {ref: <provider>}`) |
| `set_norm` returns `blocked: "instruction"` | the actor is not `curador:*` / `product` | propose it with `np_kb_propose suggest`; a curator registers it |
| The lore exists but the deep-dive ignored it | only curator/product-authored instructions count; `instructions_chars: 0` in the run summary | re-register as curator |
| The instruction asks for a facet the run drops | the facet or category is not in the org contract | name facets and categories exactly as the contract declares them (see `skills/np-kb-extend`) |
| I registered the lore and the catalog did not change | lore is projected, not applied | run a focus with `kind: lore` over the affected apps |
