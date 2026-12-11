# Dimensions

Dimensions define the variation axes (environment, country, region, etc.) to classify
scopes, services, parameters, approvals, and runtime configurations.

**IMPORTANT**: Dimensions are created at a specific NRN level, NOT necessarily at the
organization level. They cascade downward (children inherit). The same dimension cannot exist
in a parent-child relationship (but can in siblings).

They are used when creating scopes, services, deployments, and in approval policies.

## @endpoint dimension (list)

Lists dimensions available at an NRN, including dimensions inherited from upper levels. Tool:
`np_list {entity: "dimension", filters: {nrn: "<nrn>"}}`.

### Parameters
- `nrn` (query, required): NRN at any hierarchy level.
  - Scans upward: returns dimensions of the specified NRN and all its parents
  - Supports wildcards: `account=*` to scan children

### Response
```json
{
  "paging": {"total": 2, "offset": 0, "limit": 30},
  "results": [
    {
      "id": 12345,
      "name": "Environment",
      "slug": "environment",
      "nrn": "organization=1",
      "status": "active",
      "order": 1,
      "values": [
        {"id": 12346, "name": "Development", "slug": "development"},
        {"id": 12347, "name": "Production", "slug": "production"},
        {"id": 12348, "name": "Stress Test", "slug": "stress-test"}
      ],
      "created_at": "...",
      "updated_at": "..."
    }
  ]
}
```

### Key fields
- `id`: Numeric dimension ID
- `name`: Visible name (e.g., "Environment", "Country")
- `slug`: URL-friendly identifier. **This is the key used in the `dimensions` field of scopes and services**
- `nrn`: NRN where the dimension was created (can be org, account, namespace, etc.)
- `order`: Priority/display order
- `values[]`: Possible values for the dimension
  - `id`: Numeric value ID
  - `name`: Visible name (e.g., "AR", "Production")
  - `slug`: **This is the value used in the `dimensions` field** (e.g., "argentina", "production")
  - `nrn`: Value's NRN (can be a lower level than the dimension itself)

### Relationship with other entities

The `dimensions` field in scopes, services, links, approvals, and runtime configurations uses slugs:
```json
{"dimensions": {"environment": "production", "country": "argentina"}}
```
Where `"environment"` is the dimension slug and `"production"` is the value slug.

### NRN and dimension inheritance

Dimensions cascade downward in the NRN hierarchy:
- A dimension created at `organization=1` is visible in all accounts, namespaces, and applications
- A dimension created at `organization=1:account=2` is visible only in that account and its children

**Parent-child restriction**: The same dimension (same slug) cannot exist in both a parent NRN AND a child NRN. It can exist in siblings (e.g., two different accounts can have dimensions with the same slug).

### Examples
- Organization dimensions (highest level): `np_list {entity: "dimension", filters: {nrn: "organization=1"}}`
- Visible from an account (includes inherited from org): `np_list {entity: "dimension", filters: {nrn: "organization=1:account=2"}}`
- From all accounts (wildcard): `np_list {entity: "dimension", filters: {nrn: "organization=1:account=*"}}`
- Slugs and their values only: from the result, take for each entry `slug` and `values[].slug`

### Notes
- Dimensions are created at a specific NRN level, not necessarily at org level
- Dimension values can have their own NRN (at a lower level than the dimension)
- When creating a scope, `dimensions` values must match valid slugs from this endpoint
- When creating a service, `dimensions` restrict which scopes can link to it
- `ops` permissions are needed to create/modify dimensions (`np_create` / `np_patch` / `np_delete` on `dimension`; confirm with the user)
- Be cautious when adding many dimensions: it increases the scope matrix complexity

---

## @endpoint dimension (read)

Gets detail of a specific dimension (without its values). Tool: `np_read {entity: "dimension", id}`.

### Parameters
- `id` (path, required): Numeric dimension ID

### Response
```json
{"id": 12345, "name": "Environment", "nrn": "organization=1", "slug": "environment",
 "status": "active", "order": 1, "created_at": "...", "updated_at": "..."}
```

### Notes
- Does not include dimension values (use the `dimension` list to get them included)
- Useful to verify if a specific dimension exists

---

## @endpoint dimension/value (list)

Lists dimension values. Tool: `np_list {entity: "dimension/value", filters: {dimension_id: "<id>", nrn: "<nrn>"}}`.

### Parameters
- `dimension_id` (query): the dimension. Without it the list is not narrowed to one dimension;
  the `dimension` list above also embeds `values[]` per dimension.
- `nrn` (query): NRN; supports wildcards.

### Response
```json
{"paging": {"total": 10, "offset": 0, "limit": 30},
 "results": [{"id": 12349, "name": "AR", "slug": "argentina", "nrn": "organization=1",
              "status": "active", "created_at": "...", "updated_at": "..."}]}
```

### Notes
- Useful when only the values of one dimension are needed
- Individual values can have their own NRN at a lower level than the dimension

---

## @endpoint dimension/value (read)

Gets detail of a specific dimension value. Tool:
`np_read {entity: "dimension/value", params: {dimensionId: "<dimension_id>", id: "<value_id>"}}`.

### Response
```json
{"id": 12349, "name": "AR", "slug": "argentina", "nrn": "organization=1",
 "status": "active", "created_at": "...", "updated_at": "..."}
```

### Notes
- Useful to verify if a specific value exists
- The `slug` is what's used as value in the `dimensions` field of scopes/services
