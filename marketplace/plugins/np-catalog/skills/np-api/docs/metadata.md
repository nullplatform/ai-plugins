# Metadata (Catalog)

Metadata and metadata specifications for entities. Also known as **Catalog** in the
official documentation (rebranding). The catalog system allows attaching structured
and reusable metadata to entities (applications, builds, namespaces).

These endpoints live in the metadata microservice; the server routes the
entities `metadata` and `metadata/metadata_specification` there. Never build its
URL by hand. (Not to be confused with the catalog knowledge surface: `skills/np-catalog`.)

---

## @endpoint metadata/metadata_specification (list)

Gets the formal metadata schema for an entity at a specific NRN.
Returns the required fields, types, enums, and descriptions defined by the organization.
Tool: `np_list {entity: "metadata/metadata_specification", filters: {entity, nrn, merge}}`.

### Parameters
- `entity` (query, required): Entity type (`application`, `build`, `namespace`, etc.)
- `nrn` (query, required): Context NRN. Can be at namespace, account, or organization level.
- `merge` (query, optional): `true` to merge inherited specifications from upper NRN levels

### Response
```json
{
  "paging": {"offset": 0, "limit": 30},
  "results": [
    {
      "id": "uuid",
      "entity": "application",
      "metadata": "application",
      "name": "Application",
      "nrn": "organization=X:account=Y:namespace=Z",
      "schema": {
        "$schema": "http://json-schema.org/draft-07/schema#",
        "required": ["businessUnit", "pci", "slo", "applicationOwner"],
        "properties": {
          "businessUnit": {
            "type": "string",
            "description": "The business unit responsible for the service",
            "enum": ["Credits", "Payments", "OnBoarding", "KYC", "Money Market"]
          },
          "pci": {
            "type": "string",
            "description": "Whether the service is PCI compliant",
            "enum": ["Yes", "No"]
          }
        },
        "additionalProperties": false
      }
    }
  ]
}
```

### Navigation
- **← from application creation**: Needed to know what metadata to request from the user when creating an app
- **← from build metadata**: Used to validate build metadata

### Example
`np_list {entity: "metadata/metadata_specification", filters: {entity: "application", nrn: "organization=1:account=2:namespace=3", merge: true}}`

### Catalog Properties in the schema

The JSON Schema properties may have additional fields that control behavior
in the UI (Catalog system):

| Field | Description | Example |
|-------|-------------|---------|
| `visibleOn` | Controls where the field is shown in the UI | `["create", "read", "update", "list"]` |
| `tag` | Enables the field as a tag/filter in dashboards | `true` or `"custom_tag_name"` |
| `uiSchema` | Override of the automatic form layout | `{"ui:widget": "textarea"}` |
| `links` | Renders dedicated resource blocks | See official docs (`np_docs_search {query: "catalog links", section: "catalog"}`) |

**`visibleOn` values:**
- `create`: visible when creating the entity
- `read`: visible when viewing the entity
- `update`: visible when editing the entity
- `list`: visible in listings/tables

### Supported entities
- `application`: application metadata
- `build`: build metadata (e.g., test coverage, security scan results)
- `namespace`: namespace metadata

### Notes
- Schema fields are **organization-specific**: each org defines its own fields
- `merge=true` combines specifications from all NRN levels (org + account + namespace)
- The `schema` field follows JSON Schema draft-07 format
- `required` indicates mandatory fields when creating the entity
- `enum` in properties defines valid values (shown as dropdowns in the UI)
- If `results` is empty, the organization doesn't require metadata for that entity
- **Catalog vs Metadata**: "Catalog" is the new name in official documentation; the API still uses `metadata`
- Fields with `tag: true` are indexed and allow fast filtering in the UI
- `visibleOn` is key to controlling which fields appear in each UI context

---

## @endpoint metadata (read)

Reads or updates metadata values of a specific entity.

- Read: `np_read {entity: "metadata", params: {entity: "application", id: "4"}}`
- Update (merge, write): `np_patch {entity: "metadata", params: {entity: "application", id: "4"}, body: {…}}`.
  Goes through only if this connection's token allows it; show the user the body and confirm first.

### Parameters
- `entity` (path, required): Entity type (`application`, `build`, `namespace`)
- `id` (path, required): Entity ID

### Response (read)
```json
{
  "application": {
    "businessUnit": "Payments",
    "pci": "No",
    "slo": "High",
    "applicationOwner": "Jane Smith"
  },
  "additional_properties": {}
}
```

### Body (patch)
One key per metadata specification (`metadata` field of the spec), whose value must
validate against that spec's `schema`:

```json
{
  "finops": { "compute_cost": 700, "budget_assigned": 1000 },
  "metadata_application": { "APPLICATION OWNER": "Jane Smith", "PCI": "No" }
}
```

Returns `200` with the entity's full metadata after the update.

### Example
- Read application metadata: `np_read {entity: "metadata", params: {entity: "application", id: "4"}}`
- Read metadata for multiple entities by ID in one call: `needs CLI: reading the metadata of several entities at once` — no tool does it yet; read each entity.
- Update: `np_patch {entity: "metadata", params: {entity: "application", id: "4"}, body: {finops: {compute_cost: 700}}}`

### Notes
- Application metadata is also included in `np_read application` (`metadata` field)
- But the `application` list does NOT include metadata - requires an individual read
- **The patch merges per top-level key**: keys absent from the body are left untouched, but a
  key present in the body is *replaced whole*, not deep-merged. To change one field, send
  the whole document for that key — otherwise the omitted siblings are lost, and the request
  fails outright if the spec lists them under `required`
- **The path needs the `entity` segment**: pass both `entity` and `id` in `params`. Without it the
  API answers `404 Route PATCH:/{id} not found`
- **Creating a value for a spec key that is already set** fails with `400 FST_ERR_VALIDATION`
  / `Metadata for entity "X" with ID "Y" and metadata "Z" already exists` (create is not an
  upsert; the CLI `np metadata` only had `create` and `read`). To change a value use the patch above
- A payload whose top-level keys are not registered specs for that entity fails with
  `400` / `body must NOT have additional properties`. Watch for passing a spec's *inner*
  value instead of the `{<spec_key>: {...}}` envelope
