---
name: np-investigation-diagnostic
description: Use when the user asks to investigate, diagnose, look at, check, or troubleshoot any nullplatform entity (deployments, scopes, services, applications, builds, releases). Also use when the user mentions problems, errors, failures, or unhealthy states in nullplatform.
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "reading the repo's .np/application.yaml (local file): ask the user for the application, namespace and account instead"
  drop: []
---

# Nullplatform Investigation & Diagnostic

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Skill to investigate and diagnose problems in nullplatform.

## When to use

- Investigate entities with problems (status: failed, unhealthy, etc.)
- Understand what happened and who did what
- Produce complete audit reports
- Diagnose deployments, scopes, services, applications

## Required skills

This skill orchestrates two specialised skills:

| Skill | Purpose | How to load |
|-------|---------|-------------|
| `np-api` | Current state of entities | `np_skill_read {name: "np-api"}` |
| `np-lake` (`audit_events`) | Change history (audit trail) | `np_skill_read {name: "np-lake"}`; `np-audits-read` is not served here |

### Critical rule

**ALWAYS load BOTH skills at the start of an investigation.**

Never use one without the other. The API gives the current state, the audit trail gives the history. Both are needed for a complete diagnosis. (The audit trail is read from the lake table `audit_events`: see Phase 4.)

## Safety rules

**This skill is READ-ONLY**: diagnosis, not fixes.

| Allowed | Forbidden |
|---------|-----------|
| Query entity state | Modify entities |
| Get change history | Create/delete resources |
| Generate reports | Run actions |
| Analyse data | Change configuration |

Do not call `np_create` / `np_update` / `np_patch` / `np_delete` during an investigation. The one exception is the read-only agent command of Phase 4.5, which is a POST.

## Investigation process

```
1. INTAKE → 2. CONTEXT → 3. CURRENT STATE → 4. HISTORY → (4.5 K8S DEEP DIVE) → 5. ANALYSIS → 6. REPORT
```

---

### Phase 1: Intake

**Goal**: understand what is being investigated.

**Collect from the user**:

| Item | Question |
|------|----------|
| Entity ID | What is the ID? |
| Entity type | Is it a deployment, scope, service, application? |
| Symptoms | What error or problem do you see? |
| Timeline | When did it start? Intermittent or constant? |
| Impact | What is affected? Production? |

**Before asking**: apply the `np-api` pre-flight (`np_auth_status` for the organization). The repo's `.np/application.yaml` is a local file: `needs CLI: read local file`. Ask the user for the application, namespace and account instead. If the user names another entity, the user wins.

**If information is missing**: ask before continuing.

---

### Phase 2: Organizational context

**Goal**: understand where the entity lives.

**Use**: `np-api` (`np_read`, `np_list`).

**Get**:
- Hierarchy: organization → account → namespace → application
- Related entities (scopes, services, deployments)
- Organizational metadata (portfolio, tech manager, etc.)

**Questions to answer**:
- Which application does it belong to?
- Which namespace/account/organization is it in?
- What other entities are related?

---

### Phase 3: Current state

**Goal**: know how the entity is doing NOW.

**Use**: `np-api`, e.g. ``np_read {entity: "deployment", id}``, ``np_read {entity: "scope", id}``, ``np_list {entity: "deployment", filters: {application_id}}``. For logs and metrics of a scope: ``np_logs {application_id, scope_id}`` and ``np_metrics {application_id, scope_id}``.

**Get**:
- Current status
- Configuration and attributes
- Error messages
- Related entities and their state

**First, is it waiting for an approval?** A deployment in `creating_approval`, or a scope in `pending_approval` or `updating_approval`, has not failed: its approval request holds it, and says why.
- Find it: ``np_list {entity: "approval", filters: {nrn: "<entity nrn>", entity_name: "deployment"}}`` (or `"scope"`), and take the one created last. That row is the request, with its `mode`, `status` and `execution_status`: no need to read it again.
- A deployment with a `deployment_group_id` is started by its group's approval, not by its own. Find that one too: the application's NRN, `entity_name: "deployment_group"` and a `status` (without it the list is very large).
- What it waits for and what would move it: with `mode: "checklist"`, ``np_skill_read {name: "np-checklist", path: "docs/operations/request-lifecycle.md"}``. Otherwise, ``np_skill_read {name: "np-developer-actions", path: "docs/deployments.md"}`` (step 10a.1) or `docs/scopes.md` (step 9b).
- Approving, starting or cancelling it is a write: leave it as a recommendation in the report.

**Questions to answer by entity type**:

#### Service
- What is the status?
- Which actions ran?
- What does the specification say?
- Are there discrepancies between parameters and results?

#### Deployment
- Which phase is it in / did it fail in?
- What messages are there?
- Which scope and application?
- Which release/build was deployed?

#### Scope
- Is it active or failed?
- Does it have recent deployments?
- What are its capabilities?
- Which services are linked?

#### Application
- How many scopes does it have?
- Are there recent builds/releases?
- What is the overall state?

---

### Phase 4: History (audit trail)

**Goal**: know WHAT HAPPENED and WHO did it.

**Use**: the lake. `np-audits-read` is not served by this server; the data it reads comes from the lake: ``np_lake_query`` on `audit_events` (columns `entity`, `entity_id`, `method`, `status`, `url`, `date`, `user_email`, `user_id`, `affected_nrn`, `request_body`, `response_body`). **Always bound by `date`**: the table is partitioned by day. See `np-lake` for the rules.

```
np_lake_query {sql: "SELECT date, method, url, status, user_email, request_body, response_body FROM audit_events WHERE date >= now() - INTERVAL 30 DAY AND entity = {entity:String} AND entity_id = {id:String} ORDER BY date", params: {entity: "deployment", id: "<id>"}}
```

To see every event that touched an application, filter `affected_nrn LIKE '<application nrn>%'` instead. Resolve user names/emails by joining `auth_user`, not by aggregating `audit_events`.

**Get**:
- All events of the entity
- Who did what and when
- Failed operations (HTTP errors)
- Request/response payloads

**Questions to answer**:
- Who created/modified the entity?
- Were there failed attempts?
- What parameters were sent?
- Were there manual interventions?

---

### Phase 4.5: K8s deep dive (optional)

**Goal**: look at the real cluster state when the API and the audits are not enough.

**When to enter this phase** (decide proactively, without waiting for the user):

- The deployment is `success` in nullplatform but the user reports the service down.
- Action or audit messages mention `CrashLoopBackOff`, `OOMKilled`, `ImagePullBackOff`, timeouts, or ingress/route problems.
- The audit shows a successful apply but the user sees 404/5xx in production (Istio-vs-ALB class of problem).
- The user explicitly asks for K8s state or logs.

**Tool**: `np_create {entity: "controlplane/agent_command", body}`, which sends a command to the agent running in the cluster. Details and bodies: ``np_skill_read {name: "np-api", path: "docs/agent-commands.md"}``. It is a POST, so it goes through only if this connection's token allows it. Confirm with the user before sending: it runs on the customer's infrastructure.

**Safety rule**: still read-only. The agent-side wrappers only accept `get` and `logs` and block dangerous flags. Do not try to bypass them, and send no other command.

---

#### Step A: Resolve the agent selector

Given the scope/service/application you are investigating, find the selector its agent uses:

1. **Get the NRN** of the entity (you have it from Phase 2): ``np_read {entity: "scope", id}``, take `nrn`.

2. **List the agent channels for that NRN**: ``np_list {entity: "notification/channel", filters: {nrn: "<nrn>", type: "agent"}}``. The list already includes descendants.

3. **For each agent channel, get the detail**: ``np_read {entity: "notification/channel", id: "<channel_id>"}``. Take `configuration.agent.channel_selectors` (e.g. `{cluster: "runtime"}`, `{service: "my-service"}`, `{environment: "production"}`).

4. **Pick the selector**:
   - If there is one agent channel, use its `channel_selectors`.
   - If there are several, prefer the one matching the entity type you are debugging (runtime → `cluster=runtime`, service-provisioned → `service=<slug>`).
   - If the ambiguity is real, ask the user.

---

#### Step B: Run useful queries

Send the command with the NRN (Step A.1, always required) and the selector, using the commands `nullplatform/scopes/k8s/kubectl_get`, `nullplatform/scopes/k8s/kubectl_logs` or `nullplatform/scopes/k8s/troubleshooting/dump-status`:

```json
{"nrn": "<nrn>", "selector": {"cluster": "runtime"},
 "command": {"type": "exec", "data": {"cmdline": "nullplatform/scopes/k8s/kubectl_get",
   "arguments": ["pods", "-n", "<ns>", "-l", "scope_id=<id>"]}}}
```

From the response, take the output from `executions[].results.stdOut`. Read it, don't transform it.

**Useful queries (not exhaustive)**. The command is `kubectl_get` for `get …` and `kubectl_logs` for `logs …`; the text is its `arguments`:

| Symptom | Suggested arguments |
|---------|---------------------|
| Pod state of a scope | `get pods -n <ns> -l scope_id=<id>` |
| Recent cluster events | `get events -n <ns> --sort-by=.lastTimestamp` |
| Routing problem (404 Istio-vs-ALB) | `get httproute -A -l scope_id=<id>` and `get ingress -A -l scope_id=<id>` |
| State of a specific deployment | `get deployment -n <ns> <deployment-name> -o yaml` |
| CrashLoopBackOff | `logs <pod> --tail 200 --previous` |
| Multi-container crash | `logs <pod> -c <container> --tail 200 --previous` |
| Filter by label | `logs -l app=<label> --tail 100 -c <container>` |

**Argument notes**:
- The agent defaults to its `$K8S_NAMESPACE` if you pass no `-n`, but for investigations it is clearer to pass `-n` explicitly.
- For `logs`: `-f`/`--follow` are blocked. Use `--tail`, `--since`, `--previous`, `-c` to narrow.
- For `get` on `secret`: output is forced to JSON and `.data` / `.stringData` are stripped automatically. It is fine to query it.
- The agent must be active: check ``np_list {entity: "controlplane/agent", filters: {nrn}}`` and its `heartbeat`.
- If writes are not enabled on the server, say so and ask the user to run `kubectl` themselves: `needs CLI: kubectl`.

---

#### Step C: Feed the results into Phase 5

The K8s findings (pod names, status, reason, events, log lines) go into the Phase 5 analysis together with the API/audit data. Record them in the timeline:

| Source | Kind of data |
|--------|--------------|
| API | Declarative state of the entity |
| Audit | Change history |
| K8s (this phase) | Real runtime state |

---

### Phase 5: Analysis

**Goal**: correlate all the information.

**Activities**:

1. **Build a timeline**: order all events chronologically
2. **Identify discrepancies**: is any data inconsistent?
3. **Look for the root cause**: what changed before the problem?
4. **Map users**: who was involved?

**Common patterns to look for**:

| Pattern | Indicators |
|---------|------------|
| Wrong configuration | Parameters sent vs expected |
| Timeout | A long time between creation and failure |
| Permissions | 403 errors, rejected attempts |
| Manual intervention | PATCH to mark as failed |
| Data inconsistency | Different values in different sources |

---

### Phase 6: Report

**Goal**: document the findings.

**Use the report template** (below).

---

## Report template

```markdown
# {Entity type} {ID}
## {Problem summary}

| Field | Value |
|-------|-------|
| **Entity** | {type} {id} |
| **Status** | {status} |
| **Investigation date** | {today} |

---

## Executive Summary

{2-3 sentences describing what happened and why}

---

## Context Diagram

{ASCII diagram showing the organizational hierarchy and related entities}

---

## Event Timeline

| Date/Time | Event | User | Status |
|-----------|-------|------|--------|
| {timestamp} | {what happened} | {who} | {result} |

---

## Key Findings

1. {Main finding}
2. {Secondary finding}
3. {Additional finding}

---

## Root Cause

{Explanation of why the problem occurred}

---

## Users Involved

| User | Email | Actions |
|------|-------|---------|
| {name} | {email} | {what they did} |

---

## Recommendations

| Priority | Action |
|----------|--------|
| High | {immediate action} |
| Medium | {corrective action} |
| Low | {preventive improvement} |
```

---

## Reference icons

| Icon | Meaning |
|------|---------|
| ✅ | OK / Correct |
| ⚠️ | Warning / Review |
| ❌ | Error / Failed |
| 🔄 | In progress |
| 💥 | Root cause |
| 💡 | Insight |
| 👤 | User |

---

## Investigation checklist

Before finishing, verify:

- [ ] Did I load `np-api`?
- [ ] Did I query `audit_events`?
- [ ] Did I get the current state of the entity?
- [ ] Did I get the change history?
- [ ] Did I identify the root cause?
- [ ] Did I document the users involved?
- [ ] Did I consider Phase 4.5 (K8s deep dive) when the API was not enough?
- [ ] Did I produce the complete report?
