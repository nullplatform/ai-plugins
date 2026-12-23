# What an external system receives

Read this before writing or reviewing the HTTP endpoint or the workflow behind an `external` item or an external validation, and
when one that passes on a single deployment refuses a deployment group. Both dispatches carry the same fields unless this file
says otherwise. What each one answers: `docs/concepts/inputs-and-validations.md`, "The workflow side".

## Where the fields are

- **An HTTP endpoint** finds them under `notification` of the body: `{ id, source: "checklist", event, created_at, notification }`.
- **A workflow** (`np-checklist-trigger`) finds them in `steps.trigger.outputs`, with the first level in camelCase: `itemId`,
  `callbackUrl`, `deploymentDimensions`.

For both, every other key arrives in snake_case, the ones you write in `inputs` included: `releaseId` arrives as `release_id`. The
exception is the keys inside `details.<entity>.metadata`, such as `details.build.metadata`: they arrive as they were written.
Metadata anywhere else (`build.metadata`, an element of `details.deployments[]`) is converted.

```json
{
  "event": "checklist:item:validation_dispatched",
  "notification": {
    "kind": "release-window",
    "item_id": "s2__security_signoff",
    "validation_id": "window_open",
    "inputs": { "check": "security_signoff" },
    "callback_url": "<url>",
    "callback_token": "<token>",
    "details": {
      "deployments": [
        { "id": 501, "scope": { "name": "api-staging", "dimensions": { "environment": "staging" } } },
        { "id": 502, "scope": { "name": "api-production", "dimensions": { "environment": "production" } } }
      ]
    }
  }
}
```

That is part of a dispatch. All the fields:

- Always: `action`, `kind`, `run_id`, `item_id`, `callback_url`, `callback_token`, `inputs`, `approval_request_id`, `details`.
- On a deployment or a deployment group, also `application_id`, `release_id`, `build` (`id`, `branch`, `metadata`) and
  `requested_by` (`user_id`, `email`).
- On a single deployment, never on a group: `deployment_dimensions` and `metadata`. An action on a scope brings
  `deployment_dimensions` too.
- Only an external item: `timeout_seconds`.
- Only an external validation: `validation_id`, never prefixed, and `dispatch_id`, which the workflow trigger does not expose.

## Single deployment and deployment group

This is what arrives when the action creates a deployment or a group. A group has no single deployment, so the fields that
describe one are absent:

| Field | Single deployment | Deployment group |
|---|---|---|
| `details.deployments[]` | one element | one per deployment the checklist covers |
| `deployment_dimensions` | the scope's dimensions | absent |
| `metadata` | the deployment's | absent |
| `details.deployment`, `details.scope`, `details.previous_release` | present | absent |
| `details.deployment_strategy` | present when the deployment has one | absent |
| `details.deployment_group` | absent | present |
| `details.release`, `.build`, `.application`, `.namespace`, `.account`, `.organization`, `.user` | present | present |

- Each element of `details.deployments[]` is a deployment with its whole `scope`, and its `deployment_strategy` when it has one.
  In a group it also has its `previous_release`. In both cases that value is `null` when the scope has nothing deployed.
- On a composite run, the list holds only the deployments of the item's entry.
- **Any other action brings no `deployments[]`,** an update to a deployment included: `details` carries that action's entities.

## The environment

Read it from `details.deployments[].scope.dimensions`. The list arrives when a deployment or a group is created, so one validator
serves both.

```js
const deployments = details?.deployments ?? [];
const passed = deployments.length > 0 && deployments.every(({ scope }) => ALLOWED.includes(scope?.dimensions?.environment));
```

- **Check every deployment, never only the first.** One checklist can cover several environments: in the example above, a
  validator that reads `deployments[0]` looks at staging and approves production.
- **Refuse an empty list.** `every` on an empty list is `true`: it approves without looking.
- **On any other action there is no list,** and that code refuses. On an update to a deployment, read `details.scope.dimensions`
  instead, and refuse when it has no environment. A group never carries `details.scope`.
- **On a change to a scope, `details.scope` and `deployment_dimensions` show the scope as the request would leave it**
  (`docs/concepts/model.md`), so a request on a production scope can show another environment. Refuse when
  `details.requested.dimensions` is present.
- An item that runs once per deployment receives the whole list too, not only its deployment. To judge only its own, find it in the
  list by the deployment id that ends `item_id`, and refuse when it is not there.

## The item id

| The item | `item_id` |
|---|---|
| Single deployment, or a group gated by one checklist action | `security_signoff` |
| Composite run: the group's deployments meet different checklist actions | `s2__security_signoff` |
| Runs once per deployment | `security_signoff__501` |
| Both | `s2__security_signoff__501` |

- **The number is not an environment.** It is the entry's position in that group, and another group can number it differently.
- To compare the id, remove `^s\d+__` once, only at the start, and the final `__<deployment id>` when the item runs once per
  deployment. Or parse nothing: a constant in `inputs`, such as `"check": "security_signoff"`, arrives as written.
- **Answer with `callback_url` and `callback_token` as they arrived.** The token is tied to the full `item_id`, so a URL rebuilt
  with a shortened id is refused.

## Sending the data in `inputs`

When a deployment or a group is created, the environment needs no input: `details.deployments[]` already carries it. When the
specification sends data anyway, the form decides how many items a group opens:

| `inputs` reads | Single deployment | Deployment group |
|---|---|---|
| A constant, or what the group shares (`{{ context.release.id }}`) | one item | one item, or one per entry on a composite run |
| `{{ context.scope.dimensions.environment }}`, or anything of `deployment`, `scope`, `deployment_strategy` or `previous_release` | its environment | **one item per deployment**, each with its own environment. A manual item then asks for one sign-off per deployment |
| `{{ context.deployments[0].scope.dimensions.environment }}` | its environment | one item, or one per entry on a composite run, each with **only the first environment** of its checklist: the others are hidden. Avoid it |
| `{{ item.id }}`, in an external validation only | the id | the id with no `s<n>__`; an item that runs once per deployment keeps `__<deployment id>` |

- In an external item `{{ item.id }}` renders `""`: send a constant.
- A declared `for_each: deployments` also opens one item per deployment, on a single deployment too (one child, with the suffix).
  When the action brings no list, an update to a deployment included, that item opens none and is `skipped`: it checks nothing.
  The rest of the expansion: `docs/concepts/item-types.md`, "One item per deployment".

## Reviewing a validator

1. For a deployment or a group being created, the environment comes from `details.deployments[]`, not from `deployment_dimensions`,
   `details.scope` or `deployments[0]`. On an update to a deployment, it comes from `details.scope`.
2. When a deployment or a group is created, every deployment is checked, or only the item's own when it runs once per deployment,
   and an empty list is refused. On any action, a missing environment is refused.
3. The item is compared by a constant in `inputs`, or by its id without the prefix and the deployment suffix.
4. The answer goes to `callback_url` as it arrived.
5. It was tried on a single deployment, on a group gated by one action and on a composite run.
