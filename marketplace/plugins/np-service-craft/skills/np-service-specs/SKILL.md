---
name: np-service-specs
description: Use when working with nullplatform service spec files — service-spec.json.tpl, link specs (connect.json.tpl), values.yaml, attribute schemas, export configuration, and spec authoring conventions.
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "read or write the local spec files (service-spec.json.tpl, links/*.json.tpl, values.yaml); the agent works on content the user pastes and returns content to save"
    - "jq / shell validation of the files on disk (the checks are done by reading the pasted JSON)"
    - "run the service scripts that read values.yaml (yaml_value) and write outputs"
    - "np service action update --results (writes export fields back from the service workflow)"
  drop: []
---

# Nullplatform Service Specs

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Conventions for service specification files: service-spec.json.tpl, link specs, and values.yaml.

The agent has no filesystem: `needs CLI: read local files`. Ask the user to paste the file content, and return the corrected content for them to save.

## Critical Rules

1. **Schema MUST be in `attributes.schema`** — NEVER use `specification_schema` as top-level field. The terraform module passes `attributes` directly to the API. Using `specification_schema` causes "No applicable renderer found" in the UI.
2. **`visible_to` is IGNORED** in the template JSON — visibility is controlled via the `nrn` parameter in the terraform module.
3. **Link specs follow the same rule** — schema in `attributes.schema`, not `specification_schema`.
4. **VALUES is a FILE PATH** — the service scripts read values.yaml with `yaml_value()`, not jq.
5. **ALWAYS fill `name`, `slug` and `selectors` (`category`, `sub_category`, `provider`)** in `service-spec.json.tpl`, and give links the same `selectors`. They are what the nullplatform catalog and the docs Sample services page show; the docs sync flags a spec without them and keeps its old row. Never leave them empty or with the template's `My Service` / `Other`: ask the user. The slug never changes after the first release: installations and channels select on it.

## Service Spec Structure

```json
{
  "name": "Service Name",
  "slug": "service-slug",
  "type": "dependency",
  "unique": false,
  "assignable_to": "any",
  "use_default_actions": true,
  "available_links": ["connect"],
  "selectors": {
    "category": "Database|Cache|Storage|Messaging|Networking|Security",
    "imported": false,
    "provider": "AWS|Azure|GCP|any",
    "sub_category": "Relational Database|NoSQL|In-Memory Cache|..."
  },
  "attributes": {
    "schema": {
      "type": "object",
      "$schema": "http://json-schema.org/draft-07/schema#",
      "required": ["field1"],
      "properties": { ... }
    },
    "values": {}
  }
}
```

### The spec does not know who runs it

The same file registers a service in agent mode (packaged image + agent channel) and in CI
mode (`github` channel dispatching a workflow). `use_default_actions: true` generates the
action specs in both; `export` fields are written back by `np service action update --results`
in both (`needs CLI`: it runs in the service workflow, not here). Keep `slug` stable: in CI
mode the channel filters on it. Mode decision and consequences: `np_skill_read {name: "np-service-craft", path: "docs/execution-modes.md"}`.

## Field Properties

| Property | Values | Description |
|----------|--------|-------------|
| `editableOn` | `["create"]`, `["create","update"]`, `[]` | When the field can be edited. `[]` = output field |
| `visibleOn` | `["read"]` | When the field is visible. Use for output fields |
| `export` | `true`, `{"type":"environment_variable","secret":true}` | Export as env var when link activates |
| `order` | number | UI field ordering |
| `enum` | `["val1","val2"]` | Restrict to specific values |
| `default` | any | Default value |

## Field Types

| Type | editableOn | export | Use |
|------|-----------|--------|-----|
| Input (user chooses) | `["create"]` | `true` (optional) | `bucket_name`, `region` |
| Output (post-provisioning) | `[]` | `true` | `bucket_arn`, `endpoint` |
| Secret output | `[]` | `{"type":"environment_variable","secret":true}` | `secret_access_key` |

Output fields are populated post-provisioning by the `write_service_outputs` / `write_link_outputs` scripts (`needs CLI`: they run in the service workflow, not here).

## Link Spec Structure

```json
{
  "name": "Connect",
  "slug": "connect",
  "unique": false,
  "use_default_actions": true,
  "attributes": {
    "schema": {
      "type": "object",
      "properties": {
        "accessLevel": {
          "enum": ["read", "write", "read-write"],
          "type": "string",
          "default": "read-write",
          "editableOn": ["create", "update"]
        },
        "access_key_id": {
          "type": "string",
          "export": true,
          "visibleOn": ["read"],
          "editableOn": []
        },
        "secret_access_key": {
          "type": "string",
          "export": {"type": "environment_variable", "secret": true},
          "visibleOn": ["read"],
          "editableOn": []
        }
      }
    },
    "values": {}
  }
}
```

## values.yaml

Static configuration not exposed in the UI. The service scripts read it with a `yaml_value key default file` helper: the top-level `key:` line, quotes stripped, falling back to the default. Keep the fields top-level and flat so that works. Typical fields: `region`, `aws_profile`, `resource_group_name`, `account_name`.

## Validation

Local files can't be checked with jq here (`needs CLI: jq on the files`). From the pasted JSON, check by reading:

- It parses as valid JSON (service and link templates).
- `attributes.schema.type` exists in the service spec, and `attributes.schema` exists in every link spec.
- No top-level `specification_schema` in either. If present, move its content under `attributes.schema`.

To compare with what is registered, read the live spec: `np_read {entity: "service_specification", id: "<spec_id>"}`, and its link specs with `np_list {entity: "service_specification/link_specification", id: "<spec_id>"}`. Check `attributes.schema` in the results.

Registering or changing specs through the API (`np_create` / `np_patch` on `service_specification`, `link_specification`) needs this connection's token to allow it; confirm with the user first. The convention here is that the terraform module applies them.

For details on how export generates env vars, see `docs/export-parameters.md`.
