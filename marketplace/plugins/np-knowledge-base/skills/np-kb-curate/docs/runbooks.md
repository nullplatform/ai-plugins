# Curation runbooks

Every write below is a **proposal**: `np_kb_propose {op: "suggest", target_kind, target_ref, text, changeset?}`
(needs a server with proposals enabled; confirm with the user first). Put the operations you want
in `changeset` (up to 20) and the evidence in `text`. A reviewer applies them; nothing changes
until then.

## Merging duplicate nodes (e.g. `core:az7` vs `core:autoriza7`)

1. Pick the canonical one by evidence: more inbound edges AND more textual mentions in third-party docs/facets (minimizes repointing and keeps prose current). Read both: `np_kb_read graph {ref: <each>, depth: 1}` for the inbound edges, `np_kb_read search {query: <name>}` for the mentions.
2. Propose to repoint every edge of the duplicate towards the canonical node (keeps from and type): `np_kb_propose suggest {target_kind: "edge", target_ref, text, changeset}`, one change per edge. needs CLI: direct `repoint_edge`.
3. Propose marking the duplicate as a dead alias: `suggest {target_kind: "facet", target_ref: <duplicate>}` with a facet `status` saying "DUPLICATE of <canonical> — do not hang edges here" plus the identity evidence.
4. Propose the final removal and the update of textual mentions of the old slug in later passes: `suggest {target_kind: "component", target_ref: <duplicate>}`. There is no node-delete tool, on purpose.

## Enriching a bare node (referenced core/infra)

A core's knowledge lives in its consumers' facets; whoever lands on the node sees nothing.

1. `np_kb_read graph {ref: <target>}` for the consumers, then `get {ref: <consumer>, include: ["doc:book", "facet:<name>"]}` on two or three of them to read their facets and docs.
2. Propose a substantive `description` for the node: `np_kb_propose suggest {target_kind: "component", target_ref: <target>, text}`. needs CLI: direct `create_node` (upsert by slug).
3. Propose a summary facet on the node (`target_kind: "facet"`) citing the consumers' anchors + **what is NOT in the catalog** (absence is information). Honest provenance in `text`: derived from someone else's analysis = inferred; verified by you against the sources = verified.

## Focus patches on curated books

A **focus** re-analysis (`np_skill_read {name: "np-kb-extend"}`) patches the book **by section**: a heading equal
to an existing one replaces that section, any other heading is appended. When the book is
`human:curated` the sink does not touch it: it files a suggestion (`patch: true`) carrying the
sections. The facets, edges and findings of that run were written regardless.

- Review: `np_kb_read items {type: "suggestions", ref: <app>}` → the suggestion carries the sections and the intent of the run. Compare with the current book: `get {ref: <app>, include: ["doc:book"]}`.
- Accept: needs CLI: `upsert_doc` as curator, and closing the suggestion. The agent can return the merged book text (current book with the sections applied) for the user or a reviewer to apply, or the reviewer lets the `on-suggestion-approved` workflow do it with the right provenance.
- Reject: needs CLI: closing the suggestion with the reason. Nothing else changes.

## Suggestions (human-in-the-loop cycle)

`np_kb_propose suggest {target_kind, target_ref, text, changeset?}` opens one; the cycle is open → analyzing →
incorporated | rejected | partial. `np_kb_read items {type: "suggestions", ref?, status?}` shows them
(`status: "open"` for the open ones). The proposer never applies their own suggestion on curated
ground: the `on-suggestion-approved` workflow applies what was accepted with the right provenance.
An answer to an open question is a different proposal: `np_kb_read items {type: "questions"}`, then
`np_kb_propose answer {question_id, answer_kind, answer_value?, text?, evidence?}`; the question stays
open until a curator confirms it.
