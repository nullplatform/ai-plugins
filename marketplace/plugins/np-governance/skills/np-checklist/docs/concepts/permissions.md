# Roles required

Nothing is granted one capability at a time: a user (or an API key) holds a **role**, scoped by NRN, and the role brings
its capabilities. Read this when a call answers `403`, or before telling a person what to ask for.

## Who can do what

Configuring guardrails and answering them are different jobs.

| Operation | Roles |
|---|---|
| Create, update, or delete a specification | `secops`, `ops`, `admin` |
| Link or unlink a specification to an approval action | `secops`, `ops`, `admin` |
| Dry-run a specification against a context | `secops`, `ops`, `admin`, `developer` |
| Approve, reject, or withdraw an answer on a manual item | Anyone who can read the request (all roles, including `member` and `troubleshooting`), narrowed by the item's validations |
| Answer a manual item guarded by `actor.can_approve` | `admin` by default, plus any other role that holds the permission to approve the request |
| Retry an external item | The team that owns the run's NRN |
| Ask for manual review | The requester, or a user allowed to make the request |
| Read specifications and runs (state, events, logs) | All roles, including `member` and `troubleshooting` |

How to read the answering rows:
- Reading the request is the only thing the route asks for. Who among the readers may answer is the item's validations'
  decision (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`), and a refusal there is a `422`, never a `403`.
- An item with no validation on the `actor` is open to every reader, whatever its title says.
- `actor.can_approve` is the one validation that follows a role: whoever holds the permission to approve the request, on
  it or above it, passes. By default that is `admin`; the organization can give it to other roles.

## NRN scoping

Every grant is scoped by NRN. A grant on `organization=1:account=2` covers that subtree and nothing above it. A
`developer` on `organization=1:account=2:namespace=3` reads, and answers manual items on, requests under `namespace=3`,
not under a sibling namespace.

Two users with the same role can see different specifications and runs, because their grants cover different NRNs.

## When a call answers `403`

Three different `403`s: tell them apart by `title`.

| Answer | Cause | Fix |
|---|---|---|
| `403`, title "Insufficient permission" (`code: "forbidden"`) | The caller lacks the role for the operation, or their grant does not cover the request's NRN. On the item answer, retry and ask-for-manual routes, an approval that does not exist and one in another organization answer the same `403`; the reads, `can_execute`, `execute` and `cancel` answer `400` ("Approval request not found") for an unknown approval | Ask the platform team for the role on that NRN (table above). Check the grant with `${CLAUDE_PLUGIN_ROOT}/skills/np-api/scripts/check_auth.sh` |
| `403`, title "A person answers manual items with passed or failed, or withdraws a decided answer with pending" | Not a role problem. The item is not a manual item (an engine or an executor reports its status), or the status sent is not one a person sends | Answer a manual item with `passed` or `failed`, or withdraw a decided answer with `pending`. To get past a failed check, answer an `override` item. A caller who also lacks the permission to approve or deny the request gets the "Insufficient permission" `403` on a non-manual item, before this one |
| `403`, title "Only the original requester can perform this action" | Not a role problem. Asking for manual review is for the requester, or a user allowed to make the request | Ask the requester |
| `422` on an answer | An item validation refused the caller (four-eyes, `actor.can_approve`, a role rule), or the comment or the form is missing | Read `errors[]`; `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md` has the table |
