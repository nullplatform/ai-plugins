### Rule: Infrastructure changes only via IaC

**NEVER create, modify, or destroy cloud resources (AWS/Azure/GCP/OCI) or nullplatform
entities modeled in Terraform outside of the project's IaC code.** Every change goes
through `tofu/terraform plan` + `apply` against the repo's modules (`infrastructure/`,
`nullplatform/`, `nullplatform-bindings/`, `services/`, `scopes/`).

`tofu`/`terraform`, the cloud CLIs and `kubectl` are not available through this server
(`needs CLI: tofu/terraform, cloud CLIs, kubectl`). The agent returns the code and the commands
for the user to run, and never mutates by hand.

**Allowed (read-only, unrestricted)**:
- `kubectl get/describe/logs/top`, `kubectl exec` only for read-only commands inside the
  pod (`ls`, `cat`, `grep`, `curl` to GET endpoints, never `curl -X POST/PUT/DELETE`).
  `needs CLI: kubectl`; the user runs it and pastes the output.
- `aws describe-*`, `aws * list-*`, `gcloud * describe`, `az * show`, `az * list`.
  `needs CLI: cloud CLI`.
- Any read of the nullplatform API: `np_list`, `np_read`, `np_describe`. Writes (`np_create`,
  `np_update`, `np_patch`, `np_delete`) are allowed only on the endpoints listed below.
- `np_lake_query` (read-only by construction)
- Reading TF state (`tofu show`, `tofu state list`). `needs CLI: tofu`.

**Not covered by this rule — operate normally** (workflow-managed entities, not TF-modeled):
scopes, deployments, parameters, builds, releases, service/link instances, assets. These
are created and mutated through registered nullplatform workflows (themselves modeled in
TF), typically via `np-developer-actions` or the API tools. The write tools go through only if this connection's token allows them; confirm with the user before using them.

**Writes allowed on the API** (explicit allowlist): governance action items
(`action_item/*`), `notification/resend`, `controlplane/agent_command`, and the lake query.

**Prohibited (requires going through TF code)**:
- `kubectl edit/patch/apply -f/delete/replace`, `kubectl cp` against agent pods
- `aws/gcloud/az/oci` CLI create/delete/put/modify/update subcommands
- `np_create` / `np_update` / `np_patch` / `np_delete` ad hoc on entities modeled in TF
  (`service_specification`, `scope_type`, `notification/channel`, bindings, `dimension`)
- `np` CLI write subcommands that bypass registered workflows
- `helm install/upgrade/uninstall` outside of the corresponding TF module

**Correct sequence for applying TF**: always `tofu plan` first (the user runs it), show the diff
to the user (add/change/destroy counts + resources that change), wait for confirmation, and only
then propose `tofu apply` in a follow-up message. Never `plan + apply` in a single run.

**Why**: a live patch disappears on the next rollout and leaves the runtime out of sync
with the repo. If something cannot be expressed in TF yet, that is a gap to close in the
modules — not a reason to mutate by hand.

**Exceptions**: require explicit user authorization ("yes, go ahead and do this manually")
and must be recorded in a PLAN or gotcha in the corresponding repo, explaining why the
runtime diverges from the code.
