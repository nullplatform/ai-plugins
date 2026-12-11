# Create Service Flow

`needs CLI: local files, git`: this flow copies and edits a service directory in the user's
repo. Without a shell, return each file's full content for the user to save, and ask the user
to paste any reference file you need to read.

## Orientation: what gets generated, and where you change it

For the repo layout see `docs/service-structure.md`, read alongside this file.

| To change… | Edit |
|---|---|
| The fields a developer sees | `service-spec.json.tpl` → `attributes.schema.properties` |
| How those fields are laid out | same file → `attributes.schema.uiSchema` |
| Which are mandatory | → `attributes.schema.required` |
| What the application receives as env vars | the property's `export: { target: "DB_HOST" }` |
| Category / provider in the catalogue | → `selectors` |
| Which cloud resource is created | `deployment/main.tf` |
| Which actions exist | `use_default_actions: true` generates them; `workflows/<provider>/*.yaml` implements them |
| What an action does | that action's YAML plus the scripts it calls |
| How inputs reach tofu | `scripts/<provider>/build_context` |
| What flows back to nullplatform | `deployment/outputs.tf` + `scripts/<provider>/write_service_outputs` |
| Permissions granted on link | `permissions/main.tf` |
| Region, profiles, fixed names | `values.yaml` |

### Two propagation paths — the distinction that bites

**Specs are read from the repository (or `local_specs_path`) on every `apply`.** Change the
schema, the uiSchema, the selectors or the links and a `tofu apply` is enough — no rebuild.

**Everything else lives inside the image**: `scripts/`, `workflows/`, `deployment/`,
`permissions/`, `values.yaml`. Change any of those and you need rebuild → new digest → bump
`package.version` → apply.

Edit a script and only run `apply` and nothing happens: the worker keeps executing what is
baked in. It is the easiest mistake to make and the most confusing to diagnose.

**CI mode has one path only**: the runner checks the repo out at the channel's `reference`,
so a push (or a re-pointed tag) changes scripts, workflows and Terraform at once, and the
spec changes with whatever registered it (Terraform or API). Nothing is baked anywhere.

Existing service instances never move — each is bound for life to the revision it was born
with, so a new version applies only to instances created after it.

To iterate quickly, use `git_provider = "local"` with `local_specs_path`: register and test
without pushing a repo or minting a token.

## Before the code: execution mode, then repository

**Execution mode first** (`docs/execution-modes.md`): look at the NRN's agents and channels
(`np_list` of `controlplane/agent` and `notification/channel`), then ask — **Agent** (image +
package + agent channel) or **CI** (the client's workflow, `github` channel). It decides whether a
`Dockerfile` is generated, which `register` flow follows, and how `test` works. In CI mode also
read the client's workflow to learn the repository layout it expects before copying any
reference (`needs CLI: gh`, or ask the user to paste it).

Then the repository. Ask it. If nullplatform will publish the service, it gets its own
`services-<slug>` repo from `nullplatform/templates-services`:

1. Create the application from that template with **Repository visibility = public** in the
   form. It defaults to private and can't be changed later from nullplatform — patching the
   metadata does not touch GitHub; a private repo needs an org admin.
2. Scaffold the slug (template README, "Start here") — `needs CLI: git, local files`: `git mv my-service <slug>`, replace
   `my-service` everywhere, set the display name and the `selectors` (`category`,
   `sub_category`, `provider`) in the service **and** link specs — the template's
   `Other` / `Other` / `AWS` is what the catalog and the docs page would show — and check `image_name` in `release.yml`,
   `beta.yml` (`beta/` + the same) and `trivy.yml`. Commit it as `chore:`. The repo name
   must start with `services-` — the docs index finds repos by that prefix.
3. Publishing setup (Public ECR service, `NP_ARTIFACT_NRN`, betas): `np_skill_read {name: "np-package-builder", path: "docs/worker-bridge.md"}`, "nullplatform's own agent plugins".
4. **Catalog-ready check, before the first `feat:`/`fix:` release.** What the docs index and
   the nullplatform catalog show comes from this repo, so confirm every item and fix the gaps
   with the user (ask for the values only they can decide):

   | Item | Where | Check |
   |---|---|---|
   | Repo public | GitHub | visibility is `public` (`needs CLI: gh`: `gh api repos/nullplatform/<repo> --jq .visibility`) |
   | Name | GitHub | starts with `services-` |
   | Name, slug | `<slug>/specs/service-spec.json.tpl` | not `My Service` / `my-service`; the slug never changes after release |
   | Selectors | service spec **and** `specs/links/*.json.tpl` | real `category` / `sub_category` / `provider`, not `Other` |
   | Path | repo layout | the directory holding `specs/` — it is the `service_path` the docs table will show |
   | `image_name` | `release.yml`, `beta.yml`, `trivy.yml` | aligned, no `my-service` |
   | Publishing | repo settings | `AWS_ROLE_ARN_ECR_PUSH` (Public ECR service) and `NP_ARTIFACT_NRN` set |

   The template's release preflight runs the same placeholder checks
   (`python3 .github/scripts/check-scaffold.py`, `needs CLI`); the user runs it locally first so CI doesn't find them.

Then write the code with Path A or B **inside the scaffolded `<slug>/`** — keep the
template's CI, don't copy a reference repo's over it. Customer or local-only services skip
this section.

## Path A: From Reference Example

Each sample service lives in its own repo. See the Reference Repositories section in
`np-service-guide` for the resolution flow (`np_skill_read {name: "np-service-guide"}`).

1. **Pick the reference from the docs table**, not by crawling repos: read the **Samples**
   table of Sample services as the catalog explains (`np_skill_read {name: "np-rules", path: "references/scopes-services-catalog.md"}`) and
   offer the closest rows (name — it carries the platform —, category) + "Other (create new
   service)". Each row's Repository cell gives `repo/path` of that service.
2. **Clone only that repo, at its resolved tag** (catalog, notes 3–3a) — `needs CLI: git`: the user runs `git clone --depth 1 --branch <tag> https://github.com/nullplatform/<repo>.git`.
3. **Read its specs at the row's path** — `needs CLI: local files`: `<path>/specs` (`.` = repo root); from each spec take `name`, `slug`, `selectors`.
4. **Copy structure** from the reference to `services/<new-slug>/` — `needs CLI: local files`.
5. **Ask — Credential strategy** (if the service has links on a cloud provider):
   Ask how linked applications should authenticate to the provisioned resource:
   - **IAM User (access keys) (Default)**: Creates a dedicated IAM user per link, exporting `access_key_id` + `secret_access_key` as env vars. Works across any compute environment (not tied to Kubernetes). Uses `aws_iam_user` + `aws_iam_access_key` in `permissions/`.
   - **IAM Role (IRSA)**: Creates an IAM role per link with OIDC trust policy for the app's Kubernetes service account. More secure (no static credentials), but **only works if the scope infrastructure creates a dedicated K8s ServiceAccount per app** with an associated IAM role (i.e., `app_role_name` must be populated in the scope/entity attributes). Requires EKS + OIDC provider. If the scope doesn't manage per-app ServiceAccounts, this strategy will fail silently.
   - **Keep both as options**: Adds an `auth_method` field (e.g., `iam_user` or `iam_role`) to the link spec schema, allowing users to choose per-link. Both `build_permissions_context` and `permissions/main.tf` must include conditional logic to handle both strategies based on this field's value. This is a proposed convention — no existing infrastructure supports it yet.
   This is a **mandatory question** — never default to one strategy without asking. The choice affects: `permissions/` (and `permissions/variables.tf`), `specs/links/connect.json.tpl`, `scripts/<provider>/build_permissions_context`, `scripts/<provider>/write_link_outputs`, `workflows/<provider>/link.yaml`, `workflows/<provider>/link-update.yaml`, `workflows/<provider>/unlink.yaml`, and `values.yaml`.
   > **Note**: For Azure providers, the equivalent choice is Service Principal keys vs Managed Identity. For GCP, it is Service Account keys vs Workload Identity. Apply the same question pattern adapted to the cloud provider.
6. **Adapt files**:
   - `specs/service-spec.json.tpl`: change name, slug, adjust schema — **and the `uiSchema`
     inside `attributes.schema`**. It is a separate JSONForms structure whose `Control`
     entries point at properties by path (`#/properties/<name>`). Change the properties and
     leave it alone and it references fields that no longer exist: terraform applies, the API
     accepts the spec, and the failure surfaces only in the UI, to the end user, as
     "Unknown field #/properties/…". No `tofu validate` or `jq` check catches it. Rewrite it
     to match the new properties, or drop it and let the renderer lay the form out itself.
   - `specs/links/connect.json.tpl`: adjust selectors and credential fields based on auth strategy
   - `values.yaml`: update config values (add `eks_oidc_provider_arn` or `eks_cluster_name` if IRSA)
   - `entrypoint/service` and `entrypoint/link`: verify provider path
   - `deployment/main.tf`: adjust resources for chosen variants
   - `permissions/main.tf` and `permissions/variables.tf`: IAM user or IAM role based on credential strategy
   - `workflows/<provider>/link.yaml`, `link-update.yaml`: adjust steps (IRSA may not need `write_link_outputs`)
   - `Dockerfile` **at the repo root** (agent mode only — CI mode ships no image): built on
     `public.ecr.aws/nullplatform/scopes/worker-bridge`, installing the tools this service
     needs, then `COPY . /app/pkg` and the three `NP_*` env vars. If the reference service
     predates the package model it has no Dockerfile — take the template and the image
     contract from `np-package-builder`, set the slug, and install only the tools this
     service's `scripts/<provider>/` actually calls.
7. **Show summary** and suggest `/np-service-craft register <slug>`

> Note: a reference service may still be built for the legacy command-executor flow, where
> the agent cloned its repo. Copy its structure and logic, not that assumption — a new
> service in agent mode ships as an image
> (`np_skill_read {name: "np-service-creator", path: "docs/packaged-service.md"}`).
> In CI mode the same structure is checked out by the runner; keep the entrypoint (the bridge
> is harmless there) so the service can move between modes without code changes.

## Known bugs in the reference implementations

Verified in `services-rds` (now `services-postgresql-rds`). Copying a reference inherits these — fix them in your copy.

**`entrypoint/link` does not map `update`.** Its `case` handles `custom`, `create` → `link`
and `delete` → `unlink`, so `update` falls through unmapped and runs `workflows/<provider>/update.yaml`
— the **service's** update workflow, which re-applies the `deployment` module instead of the
link's permissions. Add an `"update") ACTION_TO_EXECUTE="link-update" ;;` case.

**`delete.yaml` never declares `TFSTATE_BUCKET`.** The workflow has a "cleanup tfstate
bucket" step and the `delete_tfstate_bucket` script exists, but the build-context step's
`output:` block omits the variable. The script sees it empty, prints "skipping" and exits 0,
leaving an orphaned bucket behind every delete. Declare it in that `output:` block.

**A workflow step's `output:` block is the propagation boundary, not the script's `export`.**
`build_context` exports `TOFU_MODULE_DIR="$SERVICE_PATH/deployment"`, but the link workflows
deliberately leave it out of that step's `output:` — only `build_permissions_context`
propagates it, pointing at `permissions`. Add `TOFU_MODULE_DIR` to a link workflow's
build-context output and a later `tofu destroy` on unlink inherits the **deployment** module
and destroys the real resource. Leaving it undeclared makes `do_tofu` fail loudly on an
unbound variable instead, which is the intended behaviour.

## Path B: New Service (Research-First Guided Discovery)

The flow investigates first and proposes smart defaults. The user confirms or adjusts instead of designing from scratch.

### Phase 1: What is the service?

Ask: "Describe what service you want to create" (free text)

### Phase 2: Research

**BEFORE asking more questions**, investigate:

1. **Reference repo** (see np-service-guide, Reference Repository): find a service similar to what the user described and read its spec, deployment, and workflows to understand the pattern. `needs CLI: git` to clone it; otherwise ask the user to paste the files. `np_docs_search {query: "<service topic>", section: "services"}` covers the concepts.

2. **Terraform provider documentation**: what resources exist, their parameters and reasonable defaults. This server has no web access; use what you know and ask the user to confirm against the provider docs.

3. **Build a proposal** with:
   - Suggested slug and name
   - Inferred provider and category
   - List of spec fields with types, defaults, and whether they're required
   - Which fields are output (post-provisioning) vs input (user chooses)
   - If it has links, what access levels and what credentials it exposes
   - What terraform resources it will create

### Phase 3: Propose and Confirm

Present the complete proposal to the user. Each question should have a **pre-researched default**. Example:

> Based on AWS S3 documentation and the reference service `azure-cosmos-db`, I propose:
>
> **Name**: AWS S3 Bucket | **Slug**: `aws-s3-bucket` | **Provider**: AWS | **Category**: Storage
>
> **Spec fields (what the user sees when creating)**:
> - `bucket_name` (string, required) - Bucket name
> - `region` (enum: us-east-1, us-west-2, eu-west-1, default: us-east-1)
> - `versioning` (boolean, default: true)
> - `encryption` (boolean, default: true)
>
> **Output fields (auto-populated post-creation)**:
> - `bucket_arn` (export: true)
> - `bucket_region` (export: true)
>
> **Link (connect)**: access levels read / write / read-write
> - Credentials: determined by auth strategy (next question)
>
> Do you want to adjust anything?

The user only says "yes" or tweaks what they need. They don't have to design anything from scratch.

**After confirming the proposal**, ask for the **credential strategy** (if the service has links on a cloud provider):
- **IAM User (access keys) (Default)**: Creates a dedicated IAM user per link, exporting `access_key_id` + `secret_access_key` as env vars. Works across any compute environment (not tied to Kubernetes). Uses `aws_iam_user` + `aws_iam_access_key` in `permissions/`.
- **IAM Role (IRSA)**: Creates an IAM role per link with OIDC trust policy for the app's Kubernetes service account. More secure (no static credentials), but **only works if the scope infrastructure creates a dedicated K8s ServiceAccount per app** with an associated IAM role (i.e., `app_role_name` must be populated in the scope/entity attributes). Requires EKS + OIDC provider. If the scope doesn't manage per-app ServiceAccounts, this strategy will fail silently.
- **Keep both as options**: Adds an `auth_method` field (e.g., `iam_user` or `iam_role`) to the link spec schema, allowing users to choose per-link. Both `build_permissions_context` and `permissions/main.tf` must include conditional logic to handle both strategies based on this field's value. This is a proposed convention — no existing infrastructure supports it yet.

This is a **mandatory question** — never default to one strategy without asking. The choice affects: `permissions/` (and `permissions/variables.tf`), `specs/links/connect.json.tpl`, `scripts/<provider>/build_permissions_context`, `scripts/<provider>/write_link_outputs`, `workflows/<provider>/link.yaml`, `workflows/<provider>/link-update.yaml`, `workflows/<provider>/unlink.yaml`, and `values.yaml`.

> **Note**: For Azure providers, the equivalent choice is Service Principal keys vs Managed Identity. For GCP, it is Service Account keys vs Workload Identity. Apply the same question pattern adapted to the cloud provider.

### Phase 4: Generate Files

With the confirmed proposal, generate all files using `np-service-specs` and `np-service-workflows` for conventions. Use the reference service as a base for templates (workflows, scripts, entrypoint) adapting to the specific provider and resources. Return each file's content for the user to save (`needs CLI: local files`).

**Critical: Instance name fallback** — In `build_context`, the `INSTANCE_NAME` used for cloud resource naming MUST have a fallback to `SERVICE_ID` when `.service.name` sanitizes to empty. See `np-service-workflows` docs/build-context-patterns.md "Instance Name Sanitization". If the service has a user-provided name parameter (e.g., `bucket_name_suffix`), prefer that over `.service.name`.

### Phase 5: Validate

`needs CLI: local files`. The agent can check these on files the user pastes, or the user runs the checks. What must hold:

- `specs/service-spec.json.tpl` has the schema in `attributes.schema` (`attributes.schema.type` present).
- No `specification_schema` in the service spec.
- Every `specs/links/*.json.tpl` has `attributes.schema`.
- All spec templates are valid JSON.
- `entrypoint/*` and `scripts/*/*` are executable.
- `entrypoint/entrypoint` contains the `NULLPLATFORM_API_KEY` bridge (required in agent mode; harmless and still recommended in CI mode).
- `scripts/*/build_context` merges `parameters` (warning if missing).
- `name`, `slug`, `category`, `sub_category` and `provider` are non-empty in every `specs/service-spec.json.tpl`: the nullplatform catalog and the docs Sample services page show them, and the docs sync skips or flags a spec without them. **Error** if `name` is still the template's (`My Service` / `My Scope`) or the selectors are still `Other` / `Other`.
- Every `specs/links/*.json.tpl` has `selectors` (warning if missing: use the service's).

Any **error** from the last two checks blocks the service: ask the user for the missing value
(name, category, sub-category, provider) — never invent one and never leave the template's.
This applies to every path (template, A and B) and to `modify` too.

Show summary and suggest `/np-service-craft register <slug>` — it follows
`docs/register-service.md` or `docs/register-service-ci.md` according to the mode chosen above.
