# Reports API — endpoint reference

All calls go through the `np_*` tools
(auth is the server's session). Reports are stored per-organization, resolved from the session.
`schema`, `ui_schema`, and `queries` are stored verbatim (opaque) — the API does not validate their
internal shape. `np_create` / `np_patch` / `np_delete` go through only if this connection's token allows them; confirm with the user before each.

| Operation | Body | MCP call |
|---|---|---|
| List reports | — | `np_list {entity: "report", filters: {visibility, limit, offset}}` |
| Read a report | — | `np_read {entity: "report", id}` |
| Create a report | full definition (`name` required) | `np_create {entity: "report", body}` |
| Update a report | partial definition | `np_patch {entity: "report", id, body}` |
| Delete a report | — | `np_delete {entity: "report", id}` |
| Publish the draft | `{}` (ignored) | `np_create {entity: "report/publish", id, body: {}}` |
| List the published versions | — | `np_list {entity: "report/versions", params: {id}}` |
| Roll back to a version | `{}` | `np_create {entity: "report/versions/rollback", params: {id, versionId: vid}, body: {}}` |
| Restore a version into the draft | `{}` | `np_create {entity: "report/versions/restore", params: {id, versionId: vid}, body: {}}` |
| List report categories | — | `needs CLI: report category listing` (not in the API catalog): ask the user for the category id |

Also in the catalog: `report/copy` (`np_create`), `report/unpublish`
(`np_create`), `report/visibility` (`np_patch`),
`report/published` (`np_list`) and `report/versions/published`
(`np_list`, the published version). `np_describe {entity: "report"}` shows the parameters of each.

In short: create a report with `np_create {entity: "report"}`; update one with `np_patch {entity: "report", id}`.

## Draft vs published

`create`/`update` write the **draft**. The draft is not visible as a published report until you call
`publish`, which snapshots the current draft as a new published version. `rollback` re-points the
published version to an earlier snapshot (draft untouched); `restore` copies a version back into the
draft (published untouched). Platform-visibility reports cannot be published/rolled back.

## Create/update body fields

| Field | Type | Notes |
|---|---|---|
| `name` | string | **required** on create |
| `slug` | string | URL-friendly id |
| `description` | string | |
| `schema` | object | JSON Schema (see `json-schema-reference.md`) |
| `ui_schema` | object | DynamicForm layout — **snake_case key** |
| `queries` | object | query-id → `{ source, params?, target, mapping? }` |
| `visibility` | enum | `user` (default) \| `organization` \| `platform` |
| `category_id` | uuid\|null | ask the user; category listing is a gap (`needs CLI: report category listing`) |
| `nrn_level` | enum | `organization` (default) \| `account` \| `namespace` \| `scope` |
