# Builds, Releases, and Assets

Code pipeline: Build → Asset → Release → Deployment

## @endpoint build (read)

Gets details of a build. Tool: `np_read {entity: "build", id}`.

### Parameters
- `id` (path, required): Build ID

### Response
- `id`: Numeric ID
- `status`: pending | running | success | failed | canceled
- `application_id`: Application ID
- `repository_url`: Git repository URL
- `commit_hash`: Commit SHA
- `branch`: Branch name
- `tag`: Git tag (null if not a tag build)
- `created_at`, `started_at`, `finished_at`: Timestamps
- `build_log_url`: Log URL (may be null)
- `error_message`: Error message (only if failed)
- `assets[]`: Generated artifacts
  - `id`: Asset ID
  - `type`: container
  - `uri`: Container image URI (ECR)
- `metadata`: Additional properties (only in individual read)

### Navigation
- **→ application**: `application_id` → `np_read {entity: "application", id}`
- **→ asset**: `assets[].id` → `np_read {entity: "asset", id}`
- **← application**: `np_list {entity: "build", filters: {application_id}}`

### Example
`np_read {entity: "build", id: "12345"}`

### Notes
- Failed builds don't create assets
- `tag` is only populated in tag-triggered builds
- `metadata` only available in individual read, NOT in lists

---

## @endpoint build (list)

Lists builds of an application. Tool: `np_list {entity: "build", filters: {…}}`.

### Parameters
- `application_id` (query, required): Application ID
- `status` (query): Filter by status
- `limit`, `offset` (query)

### Response
```json
{"paging": {...}, "results": [...]}
```

### Example
- `np_list {entity: "build", filters: {application_id: "4", limit: 50}}`
- `np_list {entity: "build", filters: {application_id: "4", status: "failed", limit: 50}}`

---

## @endpoint release (read)

Gets details of a release. Tool: `np_read {entity: "release", id}`.

### Parameters
- `id` (path, required): Release ID

### Response
- `id`: Numeric ID
- `application_id`: Application ID
- `build_id`: Associated build ID
- `status`: active
- `version`: Release version
- `specification`:
  - `replicas`: Number of replicas
  - `resources`: memory, cpu
  - `environment_variables`: Environment variables

### Navigation
- **→ application**: `application_id` → `np_read {entity: "application", id}`
- **→ build**: `build_id` → `np_read {entity: "build", id}`
- **← application**: `np_list {entity: "release", filters: {application_id}}`
- **← deployment**: `deployment.release_id`

### Example
`np_read {entity: "release", id: "12346"}`

---

## @endpoint release (list)

Lists releases of an application. Tool: `np_list {entity: "release", filters: {…}}`.

### Parameters
- `application_id` (query, required): Application ID
- `limit`, `offset` (query)

### Example
`np_list {entity: "release", filters: {application_id: "4", limit: 50}}`

---

## @endpoint asset (read)

Gets details of an asset (container image). Tool: `np_read {entity: "asset", id}`.

### Parameters
- `id` (path, required): Asset ID

### Response
- `id`: Numeric ID
- `type`: container
- `uri`: Full container URI (ECR URL)
- `build_id`: ID of the build that created it
- `size`: Size in bytes
- `digest`: Container hash

### Navigation
- **→ build**: `build_id` → `np_read {entity: "build", id}`

### Example
`np_read {entity: "asset", id: "12347"}`

---

## @endpoint asset (list)

Lists assets of a build. Tool: `np_list {entity: "asset", filters: {…}}`.

### Parameters
- `build_id` (query): Filter by build
- `type`, `platform`, `limit`, `offset` (query): declared by the server

### Example
`np_list {entity: "asset", filters: {build_id: "12345"}}`
