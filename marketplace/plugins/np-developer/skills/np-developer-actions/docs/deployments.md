# Deployments

Operaciones de deployment en Nullplatform: crear y gestionar despliegues.

## @action POST /deployment

Crea un nuevo deployment en un scope.

### Flujo obligatorio de deployment

**IMPORTANTE**: Un deployment requiere un proceso de discovery previo. NO asumir valores.
Seguir estos pasos en orden:

#### Paso 0: Resolver app_id por nombre (np-lake)

Si el usuario proporciona un nombre de aplicacion en lugar de un ID:

```sql
SELECT app_id, app_name, application_slug, status, nrn
FROM core_entities_application FINAL
WHERE _deleted = 0 AND app_name ILIKE '%termino%'
LIMIT 10
```

Ejecutar via `/np-lake`. Si np-lake no esta disponible, el usuario debe proporcionar el app_id directamente.

#### Paso 1: Obtener datos de la aplicacion

```bash
np-api fetch-api "/application/<app_id>"
```

Del NRN extraer `organization_id` y `account_id`.

#### Paso 2: Obtener scopes disponibles

```bash
np-api fetch-api "/scope?application_id=<app_id>"
```

Filtrar por `status: "active"` (ignorar `failed`, `deleted`, `stopped`).

Mostrar al usuario los scopes disponibles:

| Nombre | ID | Environment | Status |
|--------|----|-------------|--------|
| Production | <scope_id_1> | production | active |
| Staging | <scope_id_2> | staging | active |

**Preguntar al usuario en que scope quiere desplegar.**

> **Alternativa np-lake (preferida)**: Incluye `asset_name` que se necesita en pasos posteriores:
> ```sql
> SELECT id, name, scope_slug, status, type, provider, asset_name
> FROM core_entities_scope FINAL
> WHERE _deleted = 0 AND application_id = {app_id} AND status = 'active'
> ORDER BY name
> ```

#### Paso 3: Obtener builds disponibles

```bash
# Builds recientes de la aplicacion
np-api fetch-api "/build?application_id=<app_id>&status=success&sort=created_at:desc&limit=10"
```

Mostrar al usuario los builds disponibles:

| Build ID | Branch | Commit | Fecha |
|----------|--------|--------|-------|
| <build_id_1> | main | a1b2c3d | 2026-02-12 |
| <build_id_2> | develop | e4f5g6h | 2026-02-11 |

**Preguntar al usuario que build quiere desplegar.**

> **Alternativa np-lake**: Permite buscar por branch:
> ```sql
> SELECT id, status, branch, commit, description, created_at
> FROM core_entities_build FINAL
> WHERE _deleted = 0 AND app_id = {app_id} AND status = 'successful'
> ORDER BY created_at DESC LIMIT 10
> ```
> Filtrar por branch: `AND branch ILIKE '%feature%'`

#### Paso 4: Obtener releases del build elegido

```bash
np-api fetch-api "/release?application_id=<app_id>&build_id=<build_id>"
```

Si el build tiene un release existente, usarlo. Si no tiene release, crear uno primero
(ver seccion `## @action POST /release` mas abajo).

> **Alternativa np-lake**:
> ```sql
> SELECT id, semver, build_id, status, created_at
> FROM core_entities_release FINAL
> WHERE _deleted = 0 AND app_id = {app_id}
> ORDER BY created_at DESC LIMIT 10
> ```

#### Paso 5: Verificar asset_name del scope

**IMPORTANTE**: El scope debe tener `asset_name` configurado para poder desplegar.
Si `asset_name` es `null`, el deployment fallara con un error confuso:
`"The scope and the release belongs to different applications"`.

```bash
np-api fetch-api "/scope/<scope_id>"
```

Verificar que el campo `asset_name` no sea `null`. Valores tipicos: `"docker-image-asset"`, `"lambda-asset"`.

Si `asset_name` es `null`, se debe setear antes de desplegar:

```bash
action-api.sh exec-api --method PATCH --data '{"asset_name":"docker-image-asset"}' "/scope/<scope_id>"
```

Para saber que assets existen, consultar el release:

```bash
np-api fetch-api "/release/<release_id>"
```

Los assets disponibles dependen del template de la aplicacion. Comunes:
- `docker-image-asset`: para scopes K8s y EC2
- `lambda-asset`: para scopes serverless

**Preguntar al usuario que asset usar si hay mas de uno.**

#### Paso 6: Analisis pre-deploy

Antes de desplegar, recopilar informacion del estado actual del scope para informar al usuario.

##### 6a: Consultar deployment activo del scope

```bash
# Ver el scope para obtener el deployment activo y la configuracion
np-api fetch-api "/scope/<scope_id>"
```

Del scope extraer:
- `active_deployment`: ID del deployment activo actual (si existe)
- `domain`: URL publica del scope (si aplica)
- `capabilities.health_check`: path y configuracion del health check
- `capabilities.visibility.reachability`: si es `public` o `private`

```bash
# Ver deployments recientes del scope
np-api fetch-api "/deployment?scope_id=<scope_id>&sort=created_at:desc&limit=5"
```

##### 6b: Determinar tipo de deploy (initial vs blue-green)

Si el scope **no tiene** `active_deployment` (es null o no existe):
- Este sera un deploy **initial** (primera vez). No habra traffic switch.
- Informar: "Este es el primer deployment en este scope. Se crearan los recursos desde cero."

Si el scope **tiene** `active_deployment`:
- Este sera un deploy **blue-green** con traffic switch.
- Consultar el deployment activo para saber que version esta corriendo:

```bash
np-api fetch-api "/deployment/<active_deployment_id>?include_messages=true"
```

- Obtener el `release_id` del deployment activo y consultar el release para saber la version:

```bash
np-api fetch-api "/release/<release_id_activo>"
```

- Informar al usuario el cambio de version: "Version actual: vX.Y.Z → Nueva version: vA.B.C"

##### 6c: Comparar mensajes con deployment anterior

Si hay deployments anteriores finalizados en el scope, sirven como referencia para saber
que eventos esperar y cuanto tardo. Revisar los `messages` del ultimo deployment exitoso
(`status: finalized`) para tener una baseline de comparacion durante el monitoreo.

##### 6d: Verificar cambios de parametros

```bash
# Consultar parametros actuales del scope
np-api fetch-api "/parameter?nrn=organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>:scope=<scope_id>"
```

Si hubo cambios de parametros desde el ultimo deploy, informar al usuario cuales son
los parametros que se aplicaran con este deployment.

#### Paso 7: Armar cuestionario interactivo

Usando `AskUserQuestion`:

1. **Scope target**: opciones del paso 2
2. **Build/Release**: opciones del paso 3-4
3. **Asset**: si el scope no tiene `asset_name`, preguntar que asset usar

#### Paso 8: Confirmar con el usuario

Mostrar un resumen amigable para el usuario. NO mostrar detalles tecnicos (POST, JSON, endpoints).

Ejemplo de confirmacion:

> Voy a desplegar la aplicacion **orders-api** con estos datos:
>
> - **Scope**: Production (Kubernetes, publico)
> - **Release**: v0.0.1 (build del commit `75083ad` en branch `main`)
> - **Asset**: docker-image-asset
> - **Dominio**: orders-api-production.org-main.nullapps.io
> - **Tipo**: Deploy inicial (primera vez en este scope)
>
> ¿Confirmas?

Pedir confirmacion explicita.

#### Paso 9: Ejecutar

```bash
action-api.sh exec-api --method POST --data '<json>' "/deployment"
```

**Si retorna error "already a running deployment"**: El scope tiene un deployment previo en status
`running` que debe finalizarse primero. Ver seccion `## Error: "already a running deployment"`
mas abajo para el procedimiento de finalizacion.

#### Paso 10: Monitorear el deployment

**IMPORTANTE**: Despues de crear el deployment, monitorear su progreso.
El deployment pasa por: `creating_approval` → `creating` → `waiting_for_instances` → `running` → (usuario finaliza) → `finalizing` → `finalized`

**CRITICO - NO FINALIZAR AUTOMATICAMENTE**: Cuando el deployment llega a `running` con trafico
al 100%, **NO hacer PATCH a `finalizing`** sin confirmacion explicita del usuario. La finalizacion
**destruye la infraestructura de la version anterior** y elimina la posibilidad de rollback
instantaneo. Nullplatform mantiene ambas versiones corriendo hasta 2 horas, permitiendo rollback
automatico e instantaneo durante ese periodo. Solo finalizar si el usuario explicitamente confirma
que no necesita la ventana de rollback.

```bash
# Verificar estado del deployment (repetir cada 15-30 segundos)
np-api fetch-api "/deployment/<deployment_id>?include_messages=true"
```

**CRITICO - `creating_approval` NO se monitorea desde el deployment**: mientras haya una
aprobacion abierta, `deployment.status` se queda CLAVADO en `creating_approval` — pollearlo
no informa nada (ni siquiera cambia cuando la checklist termina de evaluar o falla). Al ver
`creating_approval` UNA vez, dejar de pollear el deployment e ir DIRECTO al paso 10a: la
señal de progreso y de terminacion vive en el approval (modo policy) o en el checklist run
(modo checklist). Se vuelve a pollear el deployment recien cuando el approval quedo
`approved`/`auto_approved` y el deployment arranco.

#### Paso 10a: Si el deployment queda en `creating_approval`

El status `creating_approval` significa que el deployment esta esperando una aprobacion —
que puede evaluarse por **policies** (modo clasico) o por **checklist** (el modo nuevo).

**Paso previo OBLIGATORIO — detectar el modo ANTES de elegir flujo** (saltearlo es la causa
tipica de quedarse esperando algo que nunca va a pasar):

```bash
# Buscar el approval del deployment y leer su modo (NRN URL-encoded: = → %3D, : → %3A)
np-api fetch-api "/approval?nrn=<deployment_nrn_encoded>" \
  | jq '.results[0] | {id, status, mode, checklist}'
```

- `mode: "checklist"` → ir DIRECTO al paso **10a-CHK** (mas abajo). No hay `policy_context`;
  todo lo que sigue de policies (10a.1–10a.4) NO aplica.
- `mode: "policy"` o `null` → seguir este flujo de policies (10a.1 en adelante).

**IMPORTANTE**: La **aprobacion** en si NO se puede hacer desde este skill — es un proceso
organizacional que pasa por canales externos (Slack, UI de Nullplatform, etc.). Sin embargo,
una vez aprobado, el **inicio del deployment** SI se puede ejecutar desde este skill via
`POST /approval/{id}/execute`.

##### 10a.1: Consultar el estado del approval via API

Usar el NRN del deployment (obtenido de la respuesta del POST /deployment) para buscar el approval:

```bash
# Buscar approval del deployment por NRN (URL-encoded: = → %3D, : → %3A)
np-api fetch-api "/approval?nrn=organization%3D<org_id>%3Aaccount%3D<acc_id>%3Anamespace%3D<ns_id>%3Aapplication%3D<app_id>%3Ascope%3D<scope_id>%3Adeployment%3D<deployment_id>"
```

Del resultado extraer:

- `status`: `pending` | `approved` | `auto_approved` | `auto_denied` | `denied` | `cancelled` | `expired`
- `execution_status`: `pending` | `executing` | `success` | `failed` | `expired`
- `policy_context.policies[]`: Policies evaluadas y si pasaron o no
- `policy_context.action`: `auto` (auto-aprobado/auto-denegado) | `manual` (requiere aprobacion humana)

**Interpretar el resultado:**

| `status` | `execution_status` | Significado | Accion |
|----------|--------------------|--------------| ------|
| `pending` | `pending` | Esperando aprobacion humana | Solicitar aprobacion por canal correspondiente |
| `approved` | `pending` | Aprobado, esperando inicio | Ejecutar `POST /approval/{id}/execute` |
| `approved` | `executing` | Ejecutandose | Esperar. Si sigue `executing`, `GET /approval/{id}/can_execute`: con `can_execute: true`, lo que lo ejecutaba se cayo (lleva mas de 60 s): reintentar con `POST /approval/{id}/execute` o cancelar con `POST /approval/{id}/cancel`; con `false` + `Approval is already executed`, sigue en curso |
| `approved` | `success` | Completado | Continuar flujo |
| `approved` | `failed` | Ejecucion fallo | Diagnosticar; se reintenta con `POST /approval/{id}/execute` |
| `approved` | `expired` | Ventana de ejecucion expiro | Informar, puede necesitar recrear |
| `auto_approved` | `*` | Policies pasaron, auto-aprobado (el engine lo arranca) | Continuar flujo; con `failed` o `executing` de mas de 60 s, como las filas de `approved` |
| `auto_denied` | - | Policies rechazaron automaticamente | Mostrar policies que fallaron, sugerir fixes |
| `denied` | - | Rechazado manualmente | Informar |
| `cancelled` | - | Cancelado | Informar |
| `expired` | - | Expiro sin respuesta | Informar, recrear deployment si necesario |

Analizar `policy_context.policies[]` para identificar que policies fallaron (`passed: false`)
y que condiciones no se cumplieron (`evaluations[].result: "not_met"`).

**Opciones segun el estado:**

1. **`auto_denied` o `denied`**: Corregir y recrear con valores que cumplan las policies,
   o escalar a un administrador
2. **`pending`**: Indicar que debe solicitar aprobación por el canal correspondiente
   (Slack, UI de Nullplatform). Si tiene permisos, puede aprobar via:
   ```bash
   action-api.sh exec-api --method POST --data '{"status":"approved"}' "/approval/<approval_id>"
   ```
3. **`approved` + `execution_status: pending`**: El deployment fue aprobado pero necesita
   ser iniciado. Ejecutar via API o desde la UI de Nullplatform
4. **`expired`**: Recrear el deployment si la ventana de aprobacion expiro

##### 10a-CHK: Approvals en modo checklist

Si el approval tiene `mode: "checklist"`, NO hay `policy_context` — la evaluacion vive en
un **checklist run**. La fila del approval trae un resumen en `checklist` (`aggregate_status`,
`final_outcome`, `outcome_reason`, `items_summary`) y el detalle completo se lee con:

```bash
np-api fetch-api "/approval/<approval_id>/checklist"
```

Del resultado importan:

- `items[]`: cada item con `id`, `title`, `description`, `behavior` (`gate` bloquea,
  `informational` no), `status` (`passed`/`failed`/`pending`/`skipped`) y — para condiciones —
  `state.details.query`: la **condicion esperada** en formato mongo-like (ej.
  `{"build.metadata.coverage": {"$gte": 80}}`). Esto es lo que la checklist valida y por que.
- `context_snapshot`: el contexto contra el que se evaluo (mismo addressing que las queries:
  `build.metadata.coverage` en la query se lee de `.build.metadata.coverage` aca). Comparar
  query vs snapshot dice EXACTAMENTE que valor no cumplio.
- `action_config.on_checklist_fail`: `deny` | `pending` (default) | `manual` — decide que pasa
  al fallar. Con `deny` el approval queda `auto_denied` (terminal, sin `ask_for_manual`); con
  `pending` aplica el loop de agente de abajo (fail retomable, nadie notificado); con `manual`
  un fail va DERECHO a review clasica (no hay fail retomable: ya esta en la waiting room, solo
  queda esperar aprobacion o cancelar).
- Un **deployment group** cuyos deployments gateados dependen de UNA sola accion de checklist tiene
  un run comun con esa accion (el approval del grupo la lleva en `approval_action_id`), que cubre
  solo esos deployments: en el run, `deployments` y `deployment_group.deployments_amount` cuentan
  solo los gateados, y el approval sigue listando el grupo entero. Un deployment cuyo scope no
  tiene approval action no se evalua.
- Un **deployment group** cuyos deployments dependen de acciones de checklist DISTINTAS tiene UN
  run compuesto, sin accion ni spec unica: `specification_id` es `null`, el approval del grupo
  tiene `approval_action_id: null`, las entradas (una por accion, con su spec y sus deployments)
  estan en `specification_snapshot.specifications[]` y todos los ids de item llevan el prefijo
  `s<n>__` (`s2__coverage_gate`). `action_config.on_checklist_fail` es el efectivo y
  `action_config.specifications[]` el de cada entrada. Una entrada con `deny` que falla falla todo el
  run; una con `manual`/`pending` espera a las demas. Mezclar acciones de checklist con acciones
  de policies en un grupo NO esta soportado (el grupo no tiene run, no se aprueba hasta que
  cada hijo con checklist termine aprobado y, mientras el run de un hijo siga abierto, tampoco
  se rechaza directo: se cancela). Detalle: → Ver /np-checklist.
- `available_actions`: verbos disponibles (`ask_for_manual`, `cancel`, `override`).
- `execution`: `{ trigger, automatic_run, on_approval }` — que hace el approval con el deployment
  al aprobarse. `on_approval: execute` → arranca solo; `wait` → espera `POST /approval/{id}/execute`.
  `trigger` es el `definition.execution_trigger` de la spec (`explicit` si no lo declara) y
  `automatic_run` dice si ninguna persona ni sistema externo intervino en el run. Lo calcula la
  API con la misma regla con que ejecuta: leerlo, no re-derivarlo (la regla completa:
  → Ver /np-checklist).

**Monitorear el RUN (no el deployment) hasta que resuelva:**

Mientras la checklist evalua (items external corriendo analisis, agentes auditando, etc.)
el deployment sigue clavado en `creating_approval` y el approval en `pending` — el UNICO
lugar donde se ve progreso es el run:

```bash
# Repetir cada 10-15 segundos MIENTRAS aggregate_status sea pending_items / pending_aggregation
np-api fetch-api "/approval/<approval_id>/checklist" | jq '{
  aggregate_status, final_outcome, outcome_reason,
  progreso: [.items[] | {id, status}] | group_by(.status) | map({(.[0].status): length}) | add
}'
```

**Condicion de terminacion — el run TERMINO cuando `aggregate_status` es `resolved`**
(o `pending_override`, que espera decision humana). Ahi `final_outcome` dice el resultado
y se sigue con la tabla de abajo. Señales tipicas de que ya no hay que esperar mas:

- `aggregate_status: resolved` + `final_outcome: approve` → el approval pasa a
  `auto_approved`. Si el deployment arranca solo lo dice `execution.on_approval`: `execute` → ya
  arranco (`execution_status` `executing` → `success`; volver al paso 10 a monitorear el
  deployment); `wait` → espera `POST /approval/{id}/execute` (tabla de abajo).
- `aggregate_status: resolved` + `final_outcome: fail` → NADA mas va a cambiar solo:
  el deployment se queda en `creating_approval` para siempre. Pasar YA al loop de agente
  o a `ask-for-manual` segun la tabla — seguir esperando es un error.
- `aggregate_status: pending_override` → un gate fallo y hay item de override pendiente:
  decision humana, no seguir polleando en loop.
- Items individuales en `failed` con el run aun `pending_items` → todavia pueden faltar
  items, pero ya se puede ir leyendo `state.details` de los fallidos para preparar el fix.

**Interpretar estados (modo checklist):**

| `status` approval | `checklist.final_outcome` | Significado | Accion |
|---|---|---|---|
| `auto_approved` | `approve` + `execution.on_approval: execute` | Gates pasaron y el deployment arranco solo | Monitorear el deployment (paso 10); con `execution_status: failed`, reintentar con `POST /approval/{id}/execute` |
| `auto_approved` | `approve` + `execution.on_approval: wait` | Gates pasaron, falta el inicio | `POST /approval/{id}/execute` para iniciar |
| `approved` | `approve_with_override` | Un gate fallo y un override lo destrabo | Segun `execution.on_approval`, como las dos filas de arriba (solo `any_approval` lo arranca solo) |
| `pending` | `null` (aggregate `pending_items`) | Items manuales/external pendientes | Ver `items_summary.first_pending_actionable_by_me`; un reviewer resuelve items via el skill np-checklist |
| `pending` | `fail` + `on_checklist_fail: pending` | **Fail retomable** — nadie fue notificado | Loop de agente (abajo) |
| `pending` | `fail` + `outcome_reason: requested_manual_review` | Ya escalado a review clasica | Esperar aprobacion humana; luego execute, salvo `execution.on_approval: execute` (`any_approval`): ahi lo arranca el approve del reviewer |
| `auto_denied` | `fail` (action con `deny`) | Gates fallaron, denegado | Corregir la causa y recrear deployment |

**Loop de agente para el fail retomable** (el caso de diseño: la checklist es una gate
educativa — p.ej. cumplimiento de decisiones de arquitectura — y un agente puede resolverla
solo, sin molestar a un humano):

```bash
# 1. Leer QUE fallo y QUE se esperaba
np-api fetch-api "/approval/<approval_id>/checklist" | jq '{
  failed_gates: [.items[] | select(.status=="failed" and .behavior=="gate")
    | {id, title, description, expected: .state.details.query}],
  contexto: .context_snapshot | {build, release, user}
}'

# 2. Arreglar la causa en el codigo/metadata (cumplir la query esperada:
#    subir cobertura, cumplir la politica de arquitectura, etc.)

# 3. Retirar este intento y redeployar — el deployment nuevo re-evalua la checklist
np-api fetch-api --method POST --data '{}' "/approval/<approval_id>/cancel"
#    (luego POST /deployment normal con el build corregido)

# 4. ULTIMO RECURSO — el gate genuinamente necesita excepcion humana:
np-api fetch-api --method POST --data '{"reason": "<por que no puedo cumplirlo>"}'   "/approval/<approval_id>/checklist/ask-for-manual"
#    Esto convierte el approval en la review CLASICA (waiting room), notifica a los
#    reviewers (recien aca — el fail retomable no notifica a nadie), y al aprobarse
#    se inicia con POST /approval/{id}/execute, salvo execution.on_approval: execute
#    (any_approval): ahi lo arranca el approve del reviewer.
```

Reglas para el agente:

1. **Preferir SIEMPRE arreglar-y-redeployar** sobre `ask-for-manual` — la checklist
   existe para enseñar el estandar, no para generar pedidos de excepcion.
2. `ask-for-manual` es requester-only: solo funciona con la misma identidad que creo
   el deployment.
3. Un item `informational` fallido NO bloquea — no gastar esfuerzo en el.
4. Los items `manual` de la checklist los resuelve un reviewer (skill np-checklist,
   `manual_approve_item.sh`); si `first_pending_actionable_by_me` no es null, el
   PROPIO caller puede resolverlo.

##### 10a.2: Mostrar detalle de policies evaluadas

Del `policy_context.policies[]` del approval, mostrar al usuario:

| Policy | Condicion | Resultado |
|--------|-----------|-----------|
| `name` | `conditions` (legible) | passed: true/false |

Esto le permite al usuario entender POR QUE se requirio aprobacion manual.

##### 10a.3: Buscar donde se puede aprobar

Consultar notification channels del account:

```bash
# Listar notification channels del account que manejan approvals
np-api fetch-api "/notification/channel?nrn=organization%3D<org_id>%3Aaccount%3D<account_id>"
```

Filtrar los resultados por `source` que incluya `"approval"`. Estos canales son los que
reciben las notificaciones de aprobacion y determinan donde el usuario puede aprobar.

**Tipos de canales de approval:**

| Tipo | Donde aprobar | Ejemplo |
|------|--------------|---------|
| `slack` | Ir al canal de Slack indicado en `configuration.channels` | El canal configurado tendra un mensaje con botones Approve/Deny |
| `http` | Webhook externo que procesa la aprobacion automaticamente | URL configurada en `configuration.url` |
| `agent` | Un agent evalua y decide automaticamente | El agent usa policies para auto-aprobar o rechazar |

**Informar al usuario:**

1. Listar los canales de approval activos encontrados
2. Indicar el tipo y destino (ej: "Hay un canal Slack `#approvals` donde podes aprobar")
3. Mencionar que tambien se puede aprobar desde la **UI de Nullplatform** (ir a la app → scope → deployment pendiente)

##### 10a.4: Monitorear hasta que se apruebe e inicie

Repetir la consulta del approval cada 15-30 segundos:

```bash
np-api fetch-api "/approval?nrn=<deployment_nrn_encoded>"
```

Cuando el approval pase a `status: approved`:
- Si `execution_status: pending`: Preguntar al usuario si quiere iniciar el deployment. Si confirma, ejecutar `POST /approval/{id}/execute` (ver seccion correspondiente mas abajo)
- Si `execution_status: executing` o `success`: ya arranco. Continuar al paso 10b/10c (monitoreo del deployment)
- Si `execution_status: failed`: el callback fallo; se reintenta con `POST /approval/{id}/execute`

**Resultado esperado del paso 10a**: El usuario sabe el estado del approval, que policies fallaron,
DONDE ir a aprobar, y puede iniciar el deployment via API una vez aprobado.

**Si el deployment es cancelado por policies** (status pasa a `cancelled` desde `creating_approval`):
- Significa que las policies evaluaron y rechazaron automaticamente
- Causas comunes: coverage < umbral requerido, vulnerabilidades criticas en el build
- Informar al usuario y sugerir: corregir el build, o desplegar manualmente desde la UI

#### Paso 10b: Si el deployment falla

Si el status es `failed`:

```bash
# Obtener el instance_id del scope
np-api fetch-api "/scope/<scope_id>"

# Consultar las actions del service
np-api fetch-api "/service/<instance_id>/action?limit=10"

# Para cada action con status=failed, obtener los messages
np-api fetch-api "/service/<instance_id>/action/<action_id>?include_messages=true"
```

**Errores comunes:**

| Sintoma | Causa probable | Diagnostico |
|---------|---------------|-------------|
| Queda en `creating_approval` y luego `cancelled` | Policies rechazan (coverage, vulns) | Revisar build quality, desplegar desde UI |
| Queda en `creating_approval` con `auto_denied` | Policies rechazaron automaticamente | Revisar `policy_context.policies[]` del approval para ver que fallo |
| Approval `pending` con `checklist.final_outcome: fail` | Fail retomable de checklist (modo checklist, `on_checklist_fail: pending`) | Leer los gates fallidos del run, arreglar la causa, cancelar y redeployar (paso 10a-CHK) |
| Approval `expired` | Ventana de aprobacion expiro sin respuesta | Recrear deployment si es necesario |
| Status `failed` sin messages | El agent no proceso la notificacion | Verificar notification channels y agent |
| BackOff events en messages | Container crashea al iniciar | Revisar logs: health check path, puerto, variables de entorno |
| Timeout en `deploying` | Health check no responde | Verificar `initial_delay_seconds`, puerto de la app |
| `finalized` pero app no responde | App arranco pero tiene errores | Revisar logs de aplicacion via telemetry |
| Queda en `pending`/`creating` sin progreso | Entity hook `before` bloqueando | `GET /entity_hook?nrn=<deployment_nrn>&entity_name=deployment` — buscar `status: pending/failed` |
| Traffic switch no avanza | Entity hook `deployment:write` bloqueando | `GET /entity_hook?nrn=<deployment_nrn>&entity_name=deployment` — buscar hooks con `on: write` |

#### Paso 10c: Cuando el deployment llega a `running` (instancias saludables, trafico en 0%)

**CRITICO - EL TRAFICO NO SE MUEVE AUTOMATICAMENTE**: Cuando el deployment llega a status `running`,
las nuevas instancias estan corriendo y saludables, pero tienen **0% de trafico**. La version
anterior sigue sirviendo el 100% del trafico. El trafico **NUNCA** se mueve solo — el agente
**DEBE** moverlo explicitamente con un PATCH al deployment. Sin este paso, la nueva version
queda corriendo pero sin recibir trafico.

Este es el momento de decidir la estrategia de traffic switch.

**Preguntar al usuario con AskUserQuestion:**

- **Opcion 1: "Despliegue gradual con monitoreo (Recomendado)"** - Mover trafico en etapas
  (10% → 50% → 100%) verificando logs, metricas y health check en cada paso. Mas seguro,
  permite detectar problemas antes de comprometer todo el trafico.
- **Opcion 2: "Despliegue rapido al 100%"** - Mover todo el trafico de una vez. Mas rapido,
  pero si hay problemas afectan a todos los usuarios inmediatamente.

##### Opcion 1: Despliegue gradual con monitoreo

Ejecutar el traffic switch en etapas. En cada etapa:

1. **Mover trafico al porcentaje indicado:**

```bash
action-api.sh exec-api --method PATCH --data '{"strategy_data":{"desired_switched_traffic":<porcentaje>}}' "/deployment/<deployment_id>"
```

2. **Esperar ~30 segundos** para que el trafico se estabilice

3. **Verificar health check:**

```bash
WebFetch https://<domain><health_check_path>
```

4. **Revisar logs buscando errores:**

```bash
np-api fetch-api "/telemetry/application/<app_id>/log?scope_id=<scope_id>&limit=50"
```

5. **Informar al usuario** el estado de cada etapa antes de continuar a la siguiente

**Etapas sugeridas:**

| Etapa | Trafico | Verificacion |
|-------|---------|-------------|
| 1 | 10% | Health check + logs. Si hay errores, preguntar si continuar o rollback |
| 2 | 50% | Health check + logs. Buscar incremento en errores o latencia |
| 3 | 100% | Health check + logs. Verificacion final completa |

**Si se detectan problemas en cualquier etapa**, informar al usuario y preguntar:

- **Rollback**: `PATCH` con `{"strategy_data": {"desired_switched_traffic": 0}}`
- **Continuar de todos modos**: Pasar a la siguiente etapa bajo riesgo del usuario

##### Opcion 2: Despliegue rapido al 100%

Mover todo el trafico de una vez:

```bash
action-api.sh exec-api --method PATCH --data '{"strategy_data":{"desired_switched_traffic":100}}' "/deployment/<deployment_id>"
```

Verificar health check y logs una vez completado.

#### Paso 10d: Despues del traffic switch al 100% - Preguntar sobre finalizacion

Una vez que el trafico esta al 100% y el deployment es estable, **la version anterior sigue
corriendo en paralelo**. Esto permite rollback instantaneo.

**Preguntar al usuario con AskUserQuestion:**

- **Opcion 1: "Mantener ventana de rollback (Recomendado)"** - No finalizar. La version anterior
  se mantiene ~2 horas. Si hay problemas, el rollback es instantaneo desde la UI o via API
  (PATCH con `desired_switched_traffic: 0`). Nullplatform finalizara automaticamente cuando expire.
- **Opcion 2: "Finalizar ahora"** - Destruir la version anterior inmediatamente. Solo elegir si
  se tiene total confianza en el deploy. **Esta accion es irreversible.**

Si el usuario elige mantener la ventana de rollback, informar:

1. El deployment queda en status `running` y es completamente funcional
2. La version anterior se limpiara automaticamente en ~2 horas
3. Para rollback: ir a la UI de Nullplatform o hacer PATCH al deployment con
   `{"strategy_data": {"desired_switched_traffic": 0}}`

Si el usuario elige finalizar, proceder con:

```bash
action-api.sh exec-api --method PATCH --data '{"status":"finalizing"}' "/deployment/<deployment_id>"
```

#### Paso 11: Verificacion post-deploy

Cuando el deployment llega a `running` con trafico al 100% (o a `finalized`):

##### 11a: Verificar health check (si scope es publico)

Si el scope tiene `capabilities.visibility.reachability: "public"` y `domain` no es null:

```bash
# Navegar el health check URL para verificar que la app responde
WebFetch https://<domain><health_check_path>
```

Donde `<domain>` viene de `/scope/<scope_id>` y `<health_check_path>` viene de
`capabilities.health_check.path` (tipicamente `/health`).

Si responde OK (ej: `{"status":"ok"}`), informar que la app esta corriendo correctamente.
Si no responde o da error, investigar logs y messages del deployment.

##### 11b: Revisar logs y metricas aplicativas

```bash
# Consultar logs recientes de la aplicacion en el scope
np-api fetch-api "/telemetry/application/<app_id>/log?scope_id=<scope_id>&limit=50"
```

Verificar que no haya errores en los logs post-deploy.

##### 11c: Comparar con deployment anterior

Si en el paso 6c se obtuvieron los messages del deployment anterior, comparar:

- Tiempos de cada fase (creating, waiting_for_instances, finalizing)
- Cantidad y tipo de eventos (probe failures, node scheduling, image pulls)
- Cualquier evento nuevo o inesperado que no aparecia en el deploy anterior

Informar al usuario si hay diferencias significativas.

---

### Prerequisito: asset_name en el scope

**CRITICO**: Antes de crear un deployment, el scope DEBE tener `asset_name` configurado.
Sin `asset_name`, la API retorna el error confuso: `"The scope and the release belongs to different applications"`.

Verificar con `GET /scope/<scope_id>` y si `asset_name` es `null`, hacer PATCH al scope primero.

### Campos requeridos (POST /deployment)

- `scope_id` (number): ID del scope target
- `release_id` (number): ID del release a desplegar

### Campos opcionales

- `application_id` (number): ID de la aplicacion (inferido del scope si no se envia)
- `description` (string): Descripcion del deployment

### Body tipico

```json
{
  "scope_id": "<scope_id>",
  "release_id": "<release_id>"
}
```

### Consultas previas (via /np-api)

- Aplicacion: `np-api fetch-api "/application/<app_id>"`
- Scopes: `np-api fetch-api "/scope?application_id=<app_id>"`
- Builds: `np-api fetch-api "/build?application_id=<app_id>&status=success&sort=created_at:desc&limit=10"`
- Releases: `np-api fetch-api "/release?application_id=<app_id>&build_id=<build_id>"`
- Deployment activo: `np-api fetch-api "/deployment?scope_id=<scope_id>&sort=created_at:desc&limit=1"`

### Respuesta

- `id`: ID del deployment creado
- `status`: `pending` inicialmente
- `scope_id`: ID del scope
- `application_id`: ID de la aplicacion
- `release_id`: ID del release
- `deployment_group_id`: ID del grupo (si aplica)

### Verificar resultado

```bash
# Verificar estado del deployment
np-api fetch-api "/deployment/<deployment_id>?include_messages=true"

# Si fallo, diagnosticar via service actions
np-api fetch-api "/scope/<scope_id>"
# → instance_id
np-api fetch-api "/service/<instance_id>/action?limit=10"
np-api fetch-api "/service/<instance_id>/action/<action_id>?include_messages=true"
```

### Notas

- **`asset_name` en el scope es OBLIGATORIO** para deployments. Sin el, da error confuso. Ver Paso 5
- El deployment usa blue-green: crea nuevas instancias, cambia trafico, y limpia las viejas
- Las actions del service muestran los pasos: `start-blue-green`, `switch-traffic`, `finalize-blue-green`
- `status: finalized` significa que el proceso termino, pero revisar messages por errores
- Si no hay builds exitosos, el usuario necesita triggear un build primero (fuera del scope de este skill)
- Los deployments multi-scope crean un `deployment_group` que agrupa los deployments individuales
- **Policies**: Si hay policies de la org (ej: coverage >= 80%, sin vulnerabilidades criticas), el deployment queda en `creating_approval` y requiere aprobacion manual por un canal externo (Slack, UI)
- **La aprobacion de deployments es un proceso organizacional externo** (Slack, UI), pero el inicio post-aprobacion SI se puede hacer via `POST /approval/{id}/execute`
- Assets tipicos: `docker-image-asset` (K8s, EC2), `lambda-asset` (serverless)
- **Error "already a running deployment"**: Ver seccion de errores de deployment mas abajo

---

## @action POST /release

Crea un release a partir de un build. Un release es necesario para desplegar.

### Flujo obligatorio

1. Obtener el build exitoso que se quiere desplegar (Paso 3 del flujo de deployment)
2. Verificar si ya existe un release para ese build (Paso 4)
3. Si no existe, crear uno con este endpoint

### Campos requeridos

- `build_id` (number): ID del build a partir del cual crear el release
- `application_id` (number): ID de la aplicacion
- `status` (string): **OBLIGATORIO** - Debe ser `"active"`. Sin este campo la API retorna 400 con `"Missing parameter: status"`

### Body tipico

```json
{
  "build_id": "<build_id>",
  "application_id": "<app_id>",
  "status": "active"
}
```

### Ejemplo

```bash
action-api.sh exec-api --method POST --data '{"build_id": 123, "application_id": 456, "status": "active"}' "/release"
```

### Respuesta

- `id`: ID del release creado
- `status`: `active`
- `build_id`: ID del build asociado
- `application_id`: ID de la aplicacion
- `assets`: Lista de assets generados (docker-image-asset, lambda-asset, etc.)

### Errores comunes

| Error | Causa | Solucion |
|-------|-------|----------|
| 400 `Missing parameter: status` | No se envio `"status": "active"` en el body | Agregar `"status": "active"` al body |

---

## @action POST /approval/{id}/execute

Inicia un deployment que ya fue aprobado. Si el deployment arranca solo al aprobarse o espera
este endpoint depende del modo:

- **Modo policy**: un `auto_approved` (las policies pasaron) arranca solo; un `approved` (aprobo
  una persona) queda en `execution_status: pending` esperando el execute.
- **Modo checklist**: lo decide `definition.execution_trigger` de la spec, y el run read
  (`GET /approval/{id}/checklist`) lo dice en `execution.on_approval`: `execute` → arranca solo;
  `wait` → queda `pending` esperando el execute. Sin el campo en la spec, espera el execute.

Un deployment que pertenece a un `deployment_group` no arranca por su propio approval: lo arranca
el approval del grupo.

### Cuando usar

Cuando un approval tiene:
- `status`: `approved` o `auto_approved`, y
- `execution_status`: `pending` (aprobado, sin iniciar), `failed` (el callback fallo: se
  reintenta con el mismo execute, en los dos modos) o `executing` que `can_execute` da como `true`
  (lleva mas de 60 s: lo que lo ejecutaba se cayo a mitad del callback; tambien se puede cancelar
  con `POST /approval/{id}/cancel`).

`GET /approval/{id}/can_execute` lo resuelve en una llamada: responde `{ can_execute, message }`,
y con `false` + `"Approval is already executed"` el deployment ya arranco (`success`, o
`executing` de menos de 60 s).

```bash
np-api fetch-api "/approval/<approval_id>/can_execute"
```

### Que hace

- **No aprueba**: sobre un approval que no esta aprobado (`pending`) responde
  `400 CANNOT_EXECUTE`: el cuerpo dice `The approval request cannot be executed`; el motivo lo da
  `GET /approval/{id}/can_execute` → `message` (`Approval is not approved`).
- **Un solo callback por approval**: toma la fila con compare-and-set (`pending` | `failed` |
  `executing` vencido → `executing`) antes de mandar el callback. Si otro la tomo antes (otro
  Start, un pipeline, el approve del reviewer), no manda nada y responde `200` con la fila como
  esta.
- **Idempotente**: con `success`, o `executing` de menos de 60 s, responde `200` con la fila como
  esta, sin segundo callback. Repetir el execute no hace nada.
- **Presupuesto de 10 s** para el callback entero. Termina `success` o `failed`; despues de un
  timeout no reintenta (el PATCH pudo haber entrado) y queda `failed`, reintentable con otro
  execute.
- **`deployment_group`**: el approval del grupo se guarda apenas contesta el callback y los
  hijos se actualizan despues, best-effort. Puede quedar el grupo `success` con los hijos
  `approved` + `pending`: lo que arranca es el grupo, y su callback ya entro.

### Flujo obligatorio

1. Consultar el approval del deployment:

```bash
np-api fetch-api "/approval?nrn=organization%3D<org_id>%3Aaccount%3D<acc_id>%3Anamespace%3D<ns_id>%3Aapplication%3D<app_id>%3Ascope%3D<scope_id>%3Adeployment%3D<deployment_id>"
```

2. Obtener el `id` del approval de la respuesta
3. Verificar con `GET /approval/{id}/can_execute` que `can_execute` sea `true` (ver "Cuando usar")
4. Confirmar con el usuario que quiere iniciar el deployment
5. Ejecutar POST /approval/{id}/execute

### Campos requeridos

No requiere body. Solo el ID del approval en la URL.

### Ejemplo

```bash
action-api.sh exec-api --method POST --data '{}' "/approval/<approval_id>/execute"
```

### Verificar resultado

Despues de ejecutar, consultar el approval nuevamente:

```bash
np-api fetch-api "/approval/<approval_id>"
```

Verificar `execution_status`: `executing` → `success` (arranco) o `failed` (el callback fallo o
se paso de los 10 s; se reintenta con el mismo execute).
Luego monitorear el deployment normalmente (Paso 10b/10c del flujo de deployment).

---

## Error: "already a running deployment"

Al intentar crear un nuevo deployment con `POST /deployment`, si el scope ya tiene un deployment
en status `running` (con trafico activo), la API retorna error 400:

```
"already a running deployment"
```

### Causa

El scope tiene un deployment previo que no fue finalizado. Nullplatform solo permite un deployment
activo por scope. Antes de crear uno nuevo, se debe finalizar el anterior.

### Solucion

1. Identificar el deployment en status `running`:

```bash
np-api fetch-api "/deployment?scope_id=<scope_id>&status=running"
```

2. Confirmar con el usuario que desea finalizar el deployment anterior (esto destruye la version
   vieja y elimina la posibilidad de rollback instantaneo)

3. Finalizar el deployment anterior:

```bash
action-api.sh exec-api --method PATCH --data '{"status":"finalizing"}' "/deployment/<old_deployment_id>"
```

4. Esperar a que el deployment anterior llegue a `status: finalized`:

```bash
np-api fetch-api "/deployment/<old_deployment_id>"
```

5. Una vez finalizado, crear el nuevo deployment normalmente con `POST /deployment`

### Nota importante

Si el deployment anterior esta en status `running` con trafico al 100%, finalizarlo es seguro
siempre y cuando la nueva version ya este lista para desplegar. La finalizacion destruye las
instancias de la version vieja, asi que asegurarse de que el usuario entiende que pierde la
posibilidad de rollback instantaneo

---

### Contexto cross-entity (np-lake)

Query unico que muestra el estado completo de deployments con scope, release y build:

```sql
SELECT d.id AS deploy_id, d.status AS deploy_status, d.created_at,
       s.name AS scope_name, s.status AS scope_status,
       r.semver, b.branch, b.commit
FROM core_entities_deployment AS d FINAL
JOIN core_entities_scope AS s FINAL ON d.scope_id = s.id
LEFT JOIN core_entities_release AS r FINAL ON d.release_id = r.id
LEFT JOIN core_entities_build AS b FINAL ON r.build_id = b.id
WHERE d._deleted = 0 AND s._deleted = 0
AND d.nrn LIKE '%application={app_id}%'
ORDER BY d.created_at DESC LIMIT 10
```

Este query reemplaza 4+ API calls secuenciales (deployment → scope → release → build).

### Audit de deployments (np-lake)

Quien creo o modifico deployments:

```sql
SELECT entity_id, user_email, method, url, date
FROM audit_events
WHERE entity = 'deployment' AND method = 'POST'
AND nrn LIKE '%application={app_id}%'
ORDER BY date DESC LIMIT 20
```

`audit_events` no tiene `_deleted` ni necesita `FINAL` (tabla append-only).
