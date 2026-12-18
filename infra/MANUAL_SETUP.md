# Manual setup, start to finish

This is the one-time setup of SurgeRunner in a customer's Azure tenant, by hand in the portal, in
the order you do it. Its twelve numbered steps are the setup steps every path follows; the scripts
and the templates do the same steps, numbered the same way, and this guide is the record of what
they create. **Using Bicep or the Deploy to Azure button? Follow [bicep/README.md](bicep/README.md)
or [deploy-repo/README.md](../README.md) instead**: the template does steps 2 to 9 and
most of 10, and those pages list the few steps left for you. **Shipping with Harness?**
[harness/README.md](harness/README.md) has the Harness pipelines for steps 3 to 8 and the deployments
([who does which step](README.md#the-setup-steps-and-who-does-each-one)).

After setup, code deploys only through GitHub Actions (or, on the Harness path, the Harness pipelines). Work the steps top to bottom and fill in
the worksheet as you go; the app settings in step 7 are a paste. **Every step from 1 to 10 also
has a script** under [scripts/setup](scripts/setup/) that does the same thing from Azure Cloud
Shell; [the scripted path](#scripted-path) below explains how to run them, together or one at a
time, over an empty tenant or over resources you already created by hand.

**You need:** an account that can create resources in the subscription (Owner or Contributor), a
Global Administrator (or Privileged Role Administrator) for the Microsoft Graph consent in step 9,
and admin rights on the GitHub repository for step 10. Plan about an hour; Cosmos DB and the
App Service take a few minutes each to provision.

**Decide before you start** (open questions in docs/PLAN.md):

| Decision | Default used below |
| --- | --- |
| Region | one region for everything: `westus2` |
| Resource group | `rg-surgerunner` (the workflows name it in `RESOURCE_GROUP`) |
| Web app name | `surgerunner-contoso` (the workflows name it in `APP_NAME`; must be unused on azurewebsites.net) |
| App Service plan | `plan-surgerunner`, **P1v3** for crawls of every OneDrive or site, **P0v3** for a pilot |
| Node runtime | **Node 24 LTS** (26 is still preview on App Service Linux) |

If you change the resource group or web app name, change `RESOURCE_GROUP` and `APP_NAME` in
`.github/workflows/deploy-dev.yml`, `deploy-staging.yml` and `swap-prod.yml` too (or the
`resourceGroup` and `appName` variables of the Harness pipelines in `infra/harness/pipelines/`), and the same names in
[scripts/setup/config.ps1](scripts/setup/config.ps1) if you use the scripts.

## Scripted path

The scripts in [scripts/setup](scripts/setup/) are the steps below as PowerShell over the Azure
CLI, one file per step, numbered like the headings. Each one looks up what exists by name before
it creates anything, so a step can run again after a failure or over resources you made in the
portal: what is there is kept or brought in line, what is missing is created, and nothing is
stored between runs. Steps 11 and 12 stay by hand.

Run them in [Azure Cloud Shell](https://shell.azure.com) (PowerShell, or type `pwsh` in the bash
shell), signed in as the account that will own the resources (Global Administrator for steps 1,
9 and 10):

```powershell
git clone https://github.com/uludwig/surgerunner-deploy.git surgerunner
cd surgerunner/infra/scripts/setup
code config.ps1          # names, region, plan size, admin group members; the defaults are the table above
./setup.ps1              # steps 1 to 10 in order, then the worksheet and what is left
./setup.ps1 -Steps 7,8   # or just some steps; each NN-*.ps1 also runs on its own
```

Add `-SetGitHubSecrets` to let step 10 write the three repository secrets and create the GitHub
environments with the GitHub CLI (`gh auth login` first); without it, the script prints the
values and you paste them. `setup.ps1` ends with the worksheet filled in from Azure, so the
values are never copied by hand.

| Step | Script | Needs |
| --- | --- | --- |
| 1 | [01-entra.ps1](scripts/setup/01-entra.ps1) | Application Administrator and Groups Administrator (or Global Administrator) |
| 2 | [02-resource-group.ps1](scripts/setup/02-resource-group.ps1) | Owner or Contributor on the subscription |
| 3 | [03-storage.ps1](scripts/setup/03-storage.ps1) | Contributor on the resource group |
| 4 | [04-cosmos.ps1](scripts/setup/04-cosmos.ps1) | Contributor on the resource group; 5 to 10 minutes |
| 5 | [05-monitoring.ps1](scripts/setup/05-monitoring.ps1) | Contributor on the resource group |
| 6 | [06-appservice.ps1](scripts/setup/06-appservice.ps1) | Contributor on the resource group |
| 7 | [07-appsettings.ps1](scripts/setup/07-appsettings.ps1) | Contributor; steps 1, 3, 4, 5 done (it reads their values) |
| 8 | [08-roles.ps1](scripts/setup/08-roles.ps1) | Owner on the resource group (role assignments) |
| 9 | [09-graph-roles.ps1](scripts/setup/09-graph-roles.ps1) | Global Administrator or Privileged Role Administrator |
| 10 | [10-github-deploy-identity.ps1](scripts/setup/10-github-deploy-identity.ps1) | Application Administrator and Owner on the web app; `gh` for `-SetGitHubSecrets` |
| 9a (optional, not run by `setup.ps1`) | [graph-app-registration.ps1](scripts/setup/graph-app-registration.ps1) | Global Administrator or Privileged Role Administrator; Contributor on the web app; `openssl` |

## Worksheet

Collect these as you go. They are the placeholders in the step 7 JSON and in the commands below.

| Placeholder | What it is | Collected in |
| --- | --- | --- |
| `<tenant-id>` | Directory (tenant) ID | step 1 |
| `<client-id>` | Application (client) ID of the `SurgeRunner` app registration | step 1 |
| `<admin-group-id>` | Object ID of the `SurgeRunner Admins` group | step 1 |
| `<lake-dfs-url>` | `https://<storage-account>.dfs.core.windows.net` | step 3 |
| `<cosmos-account>`, `<cosmos-endpoint>` | account name and `https://<cosmos-account>.documents.azure.com:443/` | step 4 |
| `<appinsights-connection-string>` | Application Insights connection string | step 5 |
| `<dce-logs-ingestion-url>`, `<dcr-immutable-id>` | logs ingestion URL of `surgerunner-dce` and the `dcr-…` immutable id of `surgerunner-logs-dcr` | step 5 |
| `<prod-host>`, `<staging-host>`, `<dev-host>` | default domain of the site and of each slot | step 6 |
| `<prod-principal-id>`, `<staging-principal-id>`, `<dev-principal-id>` | object id of each site's system-assigned identity | step 6 |
| `<graph-client-id>` | Application (client) ID of the data app registration, only if a slot or a local server signs in as one | step 9a (optional) |
| `<deploy-client-id>`, `<subscription-id>` | the GitHub deployment identity and the subscription | step 10 |

## 1. Entra ID: the sign-in app and the admin group

**Script:** [01-entra.ps1](scripts/setup/01-entra.ps1) does this step.

Entra admin center (entra.microsoft.com) → Identity → Applications → App registrations → New registration.

1. Name `SurgeRunner`. Supported account types: **single tenant**. Redirect URI: platform
   **Single-page application**, `http://localhost:3001`. Register.
2. On the Overview, write down **Application (client) ID** → `<client-id>` and **Directory (tenant) ID** → `<tenant-id>`.
3. **Expose an API** → Application ID URI → Add → accept `api://<client-id>` → Save.
   Add a scope: name `access_as_user`, who can consent: Admins and users, display name
   "Access SurgeRunner as the signed-in user". The React client asks for this scope and the server
   validates tokens for `api://<client-id>`.
4. API permissions: leave the default delegated `User.Read`. Nothing else is needed here; the
   server's own Graph access comes from managed identity in step 9.
   **In a tenant that does not let users consent to applications** (the first sign-in would show
   "Approval required"): Add a permission → My APIs → `SurgeRunner` → `access_as_user` → Add
   permissions, then **Grant admin consent for <tenant>** (Application Administrator). Both
   `User.Read` and `access_as_user` must show a green tick.
5. Optional: **App roles** → Create app role `SurgeRunner.Admin`, allowed member types
   Applications. Only needed if a daemon will call the API with its own token.
6. Groups → New group: type Security, name `SurgeRunner Admins`, add the people who may use
   SurgeRunner. Write down its **Object ID** → `<admin-group-id>`. The server refuses everyone
   else on every page and endpoint, reads included; a signed-in user outside the group sees a
   "You do not have access" page and nothing else.
7. Recommended: Enterprise applications → `SurgeRunner` → Properties → **Assignment required?**
   Yes → Save, then Users and groups → Add user/group → `SurgeRunner Admins`. This is a second
   lock in front of the first: Entra ID then refuses to issue a token to anyone outside the
   group, so they never reach the app at all. The script does not set this; do it here by hand.

The production, staging and dev hostnames are added to this registration at the end of step 6.

## 2. Resource group

**Script:** [02-resource-group.ps1](scripts/setup/02-resource-group.ps1) does this step.

Azure portal → Resource groups → Create: name `rg-surgerunner`, the region you decided. Everything
below goes in it.

**Tags:** if your organisation requires tags, add them on each create form's **Tags** tab: the
resource group, and in steps 3 to 6 the storage account, the Cosmos DB account, the Log Analytics
workspace, Application Insights, the data collection endpoint and rule, the App Service plan, the
web app and each slot (slot → **Tags**). The scripts do it from `Tags` in config.ps1, the Bicep
from its `tags` parameter.

## 3. Storage account (the data lake)

**Script:** [03-storage.ps1](scripts/setup/03-storage.ps1) does this step.

Create a resource → Storage account.

- Basics: name `surgerunnerlake<suffix>` (3 to 24 lowercase letters and digits, globally unique),
  Performance Standard, Redundancy LRS (ZRS if the customer requires it).
- Advanced: **Enable hierarchical namespace: on** (this makes it ADLS Gen2). Minimum TLS 1.2.
  Allow enabling anonymous access on individual containers: off.
- Networking: public endpoint, all networks, for now. (Private endpoints and VNet integration
  are a later hardening step; the App Service has no fixed outbound address without them.)
- Create. Then Data storage → Containers → + Container, three times: `raw`, `curated`, `latest`.
- Settings → Endpoints → Data Lake Storage: write down the URL → `<lake-dfs-url>`.

## 4. Cosmos DB (the operational store)

**Script:** [04-cosmos.ps1](scripts/setup/04-cosmos.ps1) does this step.

Create a resource → Azure Cosmos DB → **Azure Cosmos DB for NoSQL**.

- Basics: account name `surgerunner-cosmos` (or similar), capacity mode **Serverless**, no
  geo-redundancy. Keep the defaults elsewhere (Session consistency, TLS 1.2, local authentication
  on so a developer can use the primary key against the dev database).
- Create. Then write down Overview → URI → `<cosmos-endpoint>` and the account name → `<cosmos-account>`.

The app runs as a managed identity in Azure and data-plane RBAC cannot create containers, so
create the three databases and their eight containers now. Portal: Data Explorer → New Container,
picking "Create new database" the first time per database. Faster, from Cloud Shell or any `az`:

```bash
RG=rg-surgerunner; ACCOUNT=<cosmos-account>
for db in surgerunner-prod surgerunner-staging surgerunner-dev; do
  az cosmosdb sql database create -g $RG -a $ACCOUNT -n $db
  for pair in settings:/id runs:/module units:/runId drives:/id plans:/runId auditlog:/runId jobs:/id targets:/module; do
    az cosmosdb sql container create -g $RG -a $ACCOUNT -d $db -n "${pair%%:*}" -p "${pair##*:}"
  done
done
```

| Container | Partition key |
| --- | --- |
| `settings` | `/id` |
| `runs` | `/module` |
| `units` | `/runId` |
| `drives` | `/id` |
| `plans` | `/runId` |
| `auditlog` | `/runId` |
| `jobs` | `/id` |
| `targets` | `/module` |

Partition keys are fixed once created; they match `COSMOS_PARTITION_KEYS` in `shared/src/constants`.

## 5. Log Analytics and Application Insights

**Script:** [05-monitoring.ps1](scripts/setup/05-monitoring.ps1) does this step.

Optional: skip it to run without monitoring for now; step 7 then leaves the Application Insights
and `AZURE_MONITOR_*` settings out by itself (delete those lines from the paste if you paste).

Two things land in the workspace. **Application Insights** (requests, dependencies, exceptions) comes
from the App Service agent. **The server's own log lines** go through the Logs Ingestion API
(azuremonitortransport.ts) into a custom table, which
needs a data collection endpoint and rule.

1. Create a resource → Log Analytics workspace: name `surgerunner-law`, 30-day retention.
2. Create a resource → Application Insights: name `surgerunner-ai`, resource mode
   workspace-based, workspace `surgerunner-law`.
3. On its Overview, copy **Connection String** → `<appinsights-connection-string>`.
4. Monitor → Data Collection Endpoints → Create: name `surgerunner-dce`, same region. On its
   Overview, copy **Logs Ingestion** → `<dce-logs-ingestion-url>`.
5. The custom table and the rule are easiest from Cloud Shell (Bash); the portal's "New custom
   log (DCR-based)" wizard wants a sample file instead:

```bash
SUB=<subscription-id>; RG=rg-surgerunner; LOC=westus2; LAW=surgerunner-law
DCE=surgerunner-dce; DCR=surgerunner-logs-dcr; TABLE=SurgeRunnerLogs_CL; STREAM="Custom-$TABLE"
az monitor log-analytics workspace table create -g $RG --workspace-name $LAW -n $TABLE --retention-time 30 \
  --columns TimeGenerated=datetime Level=string Message=string Source=string Service=string Instance=string Environment=string Properties=string
LAW_ID=$(az monitor log-analytics workspace show -g $RG -n $LAW --query id -o tsv)
DCE_ID=$(az monitor data-collection endpoint show -g $RG -n $DCE --query id -o tsv)
DCR_URL="https://management.azure.com/subscriptions/$SUB/resourceGroups/$RG/providers/Microsoft.Insights/dataCollectionRules/$DCR?api-version=2023-03-11"
cat > dcr.json <<EOF
{ "location": "$LOC", "properties": {
  "dataCollectionEndpointId": "$DCE_ID",
  "streamDeclarations": { "$STREAM": { "columns": [
    {"name":"TimeGenerated","type":"datetime"}, {"name":"Level","type":"string"}, {"name":"Message","type":"string"},
    {"name":"Source","type":"string"}, {"name":"Service","type":"string"}, {"name":"Instance","type":"string"}, {"name":"Environment","type":"string"},
    {"name":"Properties","type":"string"} ] } },
  "destinations": { "logAnalytics": [ { "workspaceResourceId": "$LAW_ID", "name": "law" } ] },
  "dataFlows": [ { "streams": ["$STREAM"], "destinations": ["law"], "transformKql": "source", "outputStream": "$STREAM" } ] } }
EOF
az rest --method put --url "$DCR_URL" --body @dcr.json -o none
az rest --method get --url "$DCR_URL" --query properties.immutableId -o tsv   # → <dcr-immutable-id>
```

Step 8 grants the site identities **Monitoring Metrics Publisher** on the rule. Once the app runs,
`SurgeRunnerLogs_CL | order by TimeGenerated desc` in `surgerunner-law` → Logs shows its log lines.

The site and both slots share the workspace, the table and `surgerunner-ai`. To watch one of them:

```kusto
// Server log lines: Environment is the slot's LAKE_PREFIX (prod, staging, dev)
SurgeRunnerLogs_CL | where Environment == "prod" | order by TimeGenerated desc

// Application Insights requests: each slot has its own host name
requests | where url has "surgerunner-contoso-dev.azurewebsites.net" | order by timestamp desc
```

For a live tail of one slot, use that site's or slot's Monitoring → Log stream. It stays empty until
**App Service logs → Application logging** is **File System** on that site or slot (step 6 sets it;
by hand: `az webapp log config -g <resource group> -n <web app> [--slot <slot>] --docker-container-logging filesystem`).

## 6. App Service plan, web app and slots

**Script:** [06-appservice.ps1](scripts/setup/06-appservice.ps1) does this step.

Create a resource → Web App.

- Basics: name `surgerunner-contoso`; Publish **Code**; Runtime stack **Node 24 LTS**; OS **Linux**;
  the same region; Linux plan: create new `plan-surgerunner`; Pricing plan **Premium v3 P1v3** (P0v3
  for a pilot); Zone redundancy disabled.
- Deployment: Basic authentication **Disable** (the workflows deploy with OIDC, step 10);
  Continuous deployment: Disable (the repo brings its own workflows).
- Monitoring: Application Insights **No** for now (it is wired in step 7, after the settings paste).
- Create, then on the web app:
  1. Settings → Configuration → General settings: Startup Command `npm start`; Always on **On**;
     HTTP version 2.0; FTP state Disabled; Minimum inbound TLS 1.2; HTTPS Only **On**. Save.
  2. Monitoring → Health check: Enable, path `/server/ready`. Save.
  3. Settings → Identity → System assigned → Status **On** → Save. Write down the Object (principal) ID
     → `<prod-principal-id>`.
  4. Overview: write down the Default domain → `<prod-host>`.
  5. Monitoring → App Service logs → Application logging **File System**, quota 35 MB, retention 7
     days. Save. (Without it Log stream stays empty.)
- Deployment → Deployment slots → Add slot `dev` (do not clone settings), then `staging`.
  Open each slot and repeat the five sub-steps above: General settings, health check, identity on
  (→ `<dev-principal-id>`, `<staging-principal-id>`), default domain (→ `<dev-host>`, `<staging-host>`),
  App Service logs.

Finally, back in Entra: App registrations → `SurgeRunner` → Authentication → Single-page
application → Add URI, three times: `https://<prod-host>`, `https://<staging-host>`, `https://<dev-host>`.
Save.

## 7. App settings (paste)

**Script:** [07-appsettings.ps1](scripts/setup/07-appsettings.ps1) does this step.

Each site holds the same settings except four **slot settings** (marked "Deployment slot setting",
`slotSetting: true` below) that never move on swap: `APP_ROLE`, `JOBS_ENABLED`, `AZURE_COSMOS_DB`
and `LAKE_PREFIX`. They keep staging on its own database and lake prefix with jobs off, so a slot
waiting to be swapped never crawls or writes production data. `/server/bootstrap` reports them, so
a wrong slot shows up at once.

Portal: the site (or slot) → Settings → Configuration → Application settings → **Advanced edit**.
Replace the editor's contents with the matching JSON below, fill in the placeholders, OK, **Save**,
Continue. Do production, then `staging`, then `dev`. Advanced edit replaces the whole list, so on
later changes edit the list in place rather than pasting again.

Before pasting: `DUCKDB_MEMORY_LIMIT` is `1GB` for P0v3; use `2GB` on P1v3. `JOB_TIMEZONE` is the
IANA zone the cron schedules are read in. `ADMIN_GROUP_ID` is the admin group's **Object ID** (the
GUID from step 1), not its name: the server compares it to the ids of the signed-in user's groups.

**Production** (`infra/appsettings/production.json`):

```json
[
  { "name": "APP_ROLE", "value": "core", "slotSetting": true },
  { "name": "JOBS_ENABLED", "value": "true", "slotSetting": true },
  { "name": "AZURE_COSMOS_DB", "value": "surgerunner-prod", "slotSetting": true },
  { "name": "LAKE_PREFIX", "value": "prod", "slotSetting": true },
  { "name": "WEBSITE_RUN_FROM_PACKAGE", "value": "1", "slotSetting": false },
  { "name": "SCM_DO_BUILD_DURING_DEPLOYMENT", "value": "false", "slotSetting": false },
  { "name": "NODE_ENV", "value": "production", "slotSetting": false },
  { "name": "LOG_LEVEL", "value": "info", "slotSetting": false },
  { "name": "CLIENT_ID", "value": "<client-id>", "slotSetting": false },
  { "name": "TENANT_ID", "value": "<tenant-id>", "slotSetting": false },
  { "name": "ADMIN_GROUP_ID", "value": "<admin-group-id>", "slotSetting": false },
  { "name": "GRAPH_AUTH_TYPE", "value": "managedSystemIdentity", "slotSetting": false },
  { "name": "AZURE_COSMOS_ENDPOINT", "value": "<cosmos-endpoint>", "slotSetting": false },
  { "name": "AZURE_COSMOS_AUTH_TYPE", "value": "managedSystemIdentity", "slotSetting": false },
  { "name": "LAKE_ACCOUNT_URL", "value": "<lake-dfs-url>", "slotSetting": false },
  { "name": "JOB_TIMEZONE", "value": "America/Los_Angeles", "slotSetting": false },
  { "name": "PRINCIPAL_ACCESS_RESOLVE_APPS", "value": "false", "slotSetting": false },
  { "name": "DUCKDB_MEMORY_LIMIT", "value": "1GB", "slotSetting": false },
  { "name": "DUCKDB_THREADS", "value": "2", "slotSetting": false },
  { "name": "APPLICATIONINSIGHTS_CONNECTION_STRING", "value": "<appinsights-connection-string>", "slotSetting": false },
  { "name": "ApplicationInsightsAgent_EXTENSION_VERSION", "value": "~3", "slotSetting": false },
  { "name": "AZURE_MONITOR_LOGGING_ENABLED", "value": "true", "slotSetting": false },
  { "name": "AZURE_MONITOR_DCE_ENDPOINT", "value": "<dce-logs-ingestion-url>", "slotSetting": false },
  { "name": "AZURE_MONITOR_DCR_RULE_ID", "value": "<dcr-immutable-id>", "slotSetting": false },
  { "name": "AZURE_MONITOR_STREAM_NAME", "value": "Custom-SurgeRunnerLogs_CL", "slotSetting": false },
  { "name": "WEBSITE_HEALTHCHECK_MAXPINGFAILURES", "value": "5", "slotSetting": false }
]
```

**Staging slot** (`infra/appsettings/staging.json`): the same list with these first four lines.
Jobs stay off here.

```json
  { "name": "APP_ROLE", "value": "core", "slotSetting": true },
  { "name": "JOBS_ENABLED", "value": "false", "slotSetting": true },
  { "name": "AZURE_COSMOS_DB", "value": "surgerunner-staging", "slotSetting": true },
  { "name": "LAKE_PREFIX", "value": "staging", "slotSetting": true },
```

**Dev slot** (`infra/appsettings/dev.json`): the same list with these first four lines.

```json
  { "name": "APP_ROLE", "value": "core", "slotSetting": true },
  { "name": "JOBS_ENABLED", "value": "true", "slotSetting": true },
  { "name": "AZURE_COSMOS_DB", "value": "surgerunner-dev", "slotSetting": true },
  { "name": "LAKE_PREFIX", "value": "dev", "slotSetting": true },
```

The three complete files are in [infra/appsettings](appsettings/) and a test keeps them in step.
From a shell they apply with:

```bash
RG=rg-surgerunner; APP=surgerunner-contoso
az webapp config appsettings set -g $RG -n $APP --settings @infra/appsettings/production.json
az webapp config appsettings set -g $RG -n $APP --slot staging --settings @infra/appsettings/staging.json
az webapp config appsettings set -g $RG -n $APP --slot dev --settings @infra/appsettings/dev.json
```

Everything else the server reads has a default and most of it is editable in the admin Settings
page once the app is up (Graph concurrency, unit concurrency, schedules, Power BI refresh, Azure
Monitor logging). `ADMIN_GROUP_NAME` is a fallback for `ADMIN_GROUP_ID` that matches the group's display
name instead of its id; the paste does not carry it. `.env.example` in the repo
root lists the local-development equivalents.

**Application Insights is optional.** The server itself never reads
`APPLICATIONINSIGHTS_CONNECTION_STRING`; it and `ApplicationInsightsAgent_EXTENSION_VERSION=~3`
only turn on the App Service agent for Node on Linux and point it at `surgerunner-ai`. To go
without monitoring for now, skip step 5 and delete those two lines from the paste; add them back
later and the site's Monitoring → Application Insights blade shows the agent as enabled.

**Log shipping is optional too.** The four `AZURE_MONITOR_*` settings send the server's log lines
to `SurgeRunnerLogs_CL`; without step 5, delete them from the paste. They are defaults: once an admin
saves the App settings page, the values stored in Cosmos (Admin → App settings → "Ship logs to Log
Analytics", Data collection endpoint, DCR immutable id, Stream name) win over these.

## 8. Role assignments for the three identities

**Script:** [08-roles.ps1](scripts/setup/08-roles.ps1) does this step.

The site and both slots each have a system-assigned identity (step 6). Grant each of the three:

| Scope | Role | How |
| --- | --- | --- |
| Storage account (step 3) | **Storage Blob Data Contributor** | Access control (IAM) → Add role assignment → Members: Managed identity → pick the web app and its two slots |
| Cosmos DB account (step 4) | **Cosmos DB Built-in Data Contributor** | data-plane role; the portal does not list it, use the command below |
| Data collection rule `surgerunner-logs-dcr` (step 5) | **Monitoring Metrics Publisher** | the rule → Access control (IAM) → Add role assignment → Members: Managed identity → the web app and its two slots. Only if you did step 5 |

```bash
RG=rg-surgerunner; ACCOUNT=<cosmos-account>
for PID in <prod-principal-id> <staging-principal-id> <dev-principal-id>; do
  az cosmosdb sql role assignment create -g $RG -a $ACCOUNT --scope "/" --principal-id $PID \
    --role-definition-id 00000000-0000-0000-0000-000000000002
done
```

Role assignments take a minute or two to propagate; Admin → Health reports `cosmos` and `lake`
as degraded until they do (if the Cosmos role is missing the site does not start at all, and the
log stream says why). The rule's role can take up to 30 minutes; until then the App Service
log stream shows a 403 hint from the logger.

## 9. Microsoft Graph application permissions

**Script:** [09-graph-roles.ps1](scripts/setup/09-graph-roles.ps1) does this step.

The server calls Graph as the App Service managed identity. Managed identities cannot be given
Graph permissions in the portal, so an administrator runs the script once, with the three
principal ids. It needs the Microsoft.Graph PowerShell module and a Global Administrator sign-in.

```powershell
./infra/scripts/grant-graph-app-roles.ps1 -PrincipalIds @('<prod-principal-id>', '<staging-principal-id>', '<dev-principal-id>')
```

[09-graph-roles.ps1](scripts/setup/09-graph-roles.ps1) makes the same grants through the Azure
CLI (`az rest`), so in Cloud Shell no module is needed; use whichever you have open.

It grants:

- Microsoft Graph: `User.Read.All`, `GroupMember.Read.All` (the admin group check), `Files.Read.All`,
  `Sites.Read.All` and `Reports.Read.All`, all read-only.
- SharePoint: `Sites.FullControl.All` on the API *Office 365 SharePoint Online* (app id
  `00000003-0000-0ff1-ce00-000000000000`), for the SharePoint REST calls Graph cannot make. Four
  modules use it:
  - Site admin (docs/SITE_ADMIN.md) adds and removes site collection
    administrators on OneDrives and SharePoint sites. It lets the identity change every site; the
    module itself only changes anything when a confirmed run has test mode switched off.
  - Site inventory (docs/SITE_INVENTORY.md) reads site administrators,
    SharePoint groups and permissions; without it those tables stay empty.
  - Principal access (docs/PRINCIPAL_ACCESS.md) reads site collection
    administrators and SharePoint group members.
  - OneDrive report (docs/ONEDRIVE_REPORT.md) reads when each sharing
    link was created and by whom; without it those four columns stay empty.
- Optional, Microsoft Graph `Application.Read.All` (read-only): lets the principal-access module look
  apps up by id and show their names. Without it app ids are still searched. To switch it on, set
  `ResolveAppPrincipals = $true` in [config.ps1](scripts/setup/config.ps1) and run steps 7 and 9
  again; by hand, run `grant-graph-app-roles.ps1` with `-IncludeAppLookup` and set the app setting
  `PRINCIPAL_ACCESS_RESOLVE_APPS` to `true` on each slot (step 7); with Bicep, pass
  `resolveAppPrincipals=true` to [main.bicep](bicep/main.bicep).

To add the SharePoint permission to identities set up before it was part of this step, run the step
again (both scripts keep what is already granted), then restart each slot so it requests a new
SharePoint token.

If a run fails with `ManagedIdentityCredential: ... Attempted to use the IMDS endpoint, but it is
not available`, the site or slot that ran it has no system-assigned identity. Identities are per
slot: turning one on for the site does nothing for `dev` or `staging`. Turn it on for that slot
(step 6), then repeat steps 8 and 9 for its new principal id and restart the slot. Admin → Health
on that slot's site shows the `graph` check as failed with this cause until it is fixed.
If the slot does have an identity and the error also lists a PowerShell or Visual Studio Code
credential failure, the run was executed by a local development server that shares the slot's
Cosmos database (it holds the scheduler lease and claims the slot's runs). Give each developer
their own `AZURE_COSMOS_DB` (`.env.example` has `surgerunner-local-yourname`); a local server now
refuses to start its engine on a slot's database (README.md, Local development).

For local development the server cannot use a managed identity; it signs in as an app
registration with the same permissions. Creating that registration, its permissions and its secret
or certificate is [9a, for local development](#for-local-development) below.

### 9a. Optional: an app registration instead of the managed identity

A slot can read the tenant as an app registration (the "Graph client") instead of its managed
identity. The choice is three app settings on that slot; nothing else about the slot changes (the
lake, Cosmos and log shipping keep using the managed identity). The same app registration is what
a local development server signs in as ([for local development](#for-local-development) below).

Use it when something needs a real application id. The known case is
[Service prioritization in SharePoint](https://learn.microsoft.com/en-us/sharepoint/sharepoint-prioritization):
its settings page in the Microsoft 365 admin center refused a managed identity's application id
(tried on 2026-11-12), and Microsoft's metered API setup says managed identities are not supported.

What it costs: the tenant-wide read permissions and SharePoint full control then sit on an app
registration whose private key is stored in an app setting. Anyone who can read that slot's
configuration, or who can add a credential to the app registration, can use those permissions from
outside Azure. A managed identity has no credential to copy. Give the app registration no owners,
and store the certificate as a Key Vault reference if you have a vault.

What you end up with on the slot:

| App setting | Value |
| --- | --- |
| `GRAPH_AUTH_TYPE` | `clientCertificate` |
| `GRAPH_CLIENT_ID` | the app registration's Application (client) ID, `<graph-client-id>` |
| `GRAPH_CLIENT_CERTIFICATE` | the certificate **with its private key**, base64 on one line |

**Script:** [graph-app-registration.ps1](scripts/setup/graph-app-registration.ps1) does steps 1 to 7
for one slot, from Azure Cloud Shell (PowerShell), signed in as a Global Administrator. It is not
part of `setup.ps1`. Steps 8 to 10 stay by hand.

**Bicep:** a slot switched this way must be listed in `appRegistrationSites` in the parameters
of any later Bicep deployment, or the deployment puts it back on the managed identity
([bicep/README.md](bicep/README.md), "Managed identity first, app registration when needed").

```powershell
cd surgerunner/infra/scripts/setup
./graph-app-registration.ps1 -Slot dev                               # creates 'SurgeRunner data' when missing
./graph-app-registration.ps1 -Slot dev -ClientId <graph-client-id>   # or use a registration you already have
./graph-app-registration.ps1 -Slot dev -RenewCertificate             # a new certificate, a year later
```

It keeps what is already there (permissions, other certificates and secrets on the registration),
so it can run again, and over a registration made by hand. `-Slot` is `dev`, `staging` or
`production`. `-SkipSlotSettings` stops after the permissions.

By hand, in the order you do it:

1. **Create the app registration, or pick the one you have.** Entra admin center
   (entra.microsoft.com) → Identity → Applications → App registrations → New registration. Name
   `SurgeRunner data`, supported account types **single tenant**, no redirect URI, Register. On
   the Overview, write down **Application (client) ID** → `<graph-client-id>`.

   The registration made for local development works as well; open it instead. Do not use the
   sign-in registration from step 1: it must stay without data permissions.
2. **Add the Microsoft Graph permissions.** On the registration: API permissions → Add a
   permission → tab **Microsoft APIs** → **Microsoft Graph** → **Application permissions** (not
   Delegated). Type each name in the search box, tick it, and when all are ticked press Add
   permissions:

   | Permission | Found under | Needed for |
   | --- | --- | --- |
   | `User.Read.All` | User | looking users up by UPN, OneDrive owners |
   | `GroupMember.Read.All` | GroupMember | group members, the admin group check |
   | `Files.Read.All` | Files | the OneDrive crawl: items, permissions, sharing links |
   | `Sites.Read.All` | Sites | the site list and site metadata |
   | `Reports.Read.All` | Reports | the Microsoft 365 usage reports (coverage checks, site inventory) |
   | `Application.Read.All` | Application | only if `PRINCIPAL_ACCESS_RESOLVE_APPS` is `true` |

3. **Add the SharePoint permission.** Add a permission again → tab **Microsoft APIs** →
   **SharePoint** (not Microsoft Graph) → **Application permissions** → open **Sites** → tick
   `Sites.FullControl.All` → Add permissions. This is what the SharePoint REST calls use (site
   admin, site inventory, principal access, the OneDrive report's sharing link dates; step 9 lists
   what each does with it). A registration that only served local development with a secret does
   not have it yet.
4. **Grant admin consent.** Still on API permissions, press **Grant admin consent for
   \<tenant\>** → Yes. Every row from steps 2 and 3 must now show type **Application** and status
   **Granted for \<tenant\>**. A row that shows "Not granted" has no effect; a row of type
   Delegated is the wrong kind, remove it and add the Application one.
5. **Make a certificate.** In Cloud Shell (bash) or a terminal on a Mac or Linux:

   ```bash
   openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=SurgeRunner data" \
     -keyout surgerunner-data.key -out surgerunner-data.crt
   ```

   This writes two files: `surgerunner-data.crt` is the certificate (public), and
   `surgerunner-data.key` is its private key (the secret).
6. **Upload the certificate to the app registration.** Certificates & secrets → tab
   **Certificates** → Upload certificate → choose `surgerunner-data.crt` → Add. In Cloud Shell,
   download the file first (Manage files → Download), or upload it from the shell:

   ```bash
   az ad app credential reset --id <graph-client-id> --cert "@surgerunner-data.crt" --append
   ```

   `--append` matters: without it the command removes the registration's other certificates and
   secrets, including the secret local development uses.

   The row the portal now shows has a **Certificate ID** and a **Thumbprint**. Neither goes into
   an app setting. They only name the public certificate; Entra never receives the private key,
   and the server needs the private key to sign each token request. That is why
   `GRAPH_CLIENT_CERTIFICATE` holds the `.key` and the `.crt` together, and why a certificate
   that was uploaded earlier without keeping its `.key` cannot be used: make a new one (an app
   registration can hold several).
7. **Set the three app settings on the slot.** From the folder that holds the two files (leave
   out `--slot dev` for production):

   ```bash
   az webapp config appsettings set -g <resource-group> -n <web-app> --slot dev --slot-settings \
     GRAPH_AUTH_TYPE=clientCertificate \
     GRAPH_CLIENT_ID=<graph-client-id> \
     GRAPH_CLIENT_CERTIFICATE="$(cat surgerunner-data.key surgerunner-data.crt | base64 | tr -d '\n')"
   az webapp restart -g <resource-group> -n <web-app> --slot dev
   rm surgerunner-data.key
   ```

   Or in the portal: print the value with
   `cat surgerunner-data.key surgerunner-data.crt | base64 | tr -d '\n'`, then the slot →
   Advanced edit (as in step 7). Change the existing `GRAPH_AUTH_TYPE` entry and add the other
   two; do not paste over the whole list:

   ```json
   { "name": "GRAPH_AUTH_TYPE", "value": "clientCertificate", "slotSetting": true },
   { "name": "GRAPH_CLIENT_ID", "value": "<graph-client-id>", "slotSetting": true },
   { "name": "GRAPH_CLIENT_CERTIFICATE", "value": "<the base64 line>", "slotSetting": true }
   ```

   OK, Save, and restart the slot. They are deployment slot settings so a swap does not carry one
   slot's choice to another. `GRAPH_CLIENT_CERTIFICATE` takes the private key and the certificate
   in PEM, as text or base64 on one line; a PFX file is not accepted. With a vault, store the PEM
   text as a secret and set the value to `@Microsoft.KeyVault(SecretUri=<secret uri>)`.
8. **Check.** Sign in to the dev site and open Admin → Health: the `graph` check reads
   `token acquired (client certificate)`. Admin → System shows the three values under Microsoft
   Graph (the certificate only as set or not set). Then start two small runs, which between them
   use every permission: a site inventory for one site, and a OneDrive report for one user who
   has shared something (the `LinkCreated` column is filled through SharePoint REST).
9. **Power BI.** If the refresh after a run is switched on, add the app registration to the
   security group that may use the Power BI API and to the workspace, as was done for the slot
   identities (powerbi/README.md, step 7). The refresh uses the same identity.
10. **Service prioritization.** Microsoft 365 admin center → Billing → Pay-as-you-go → Services
    Prioritization in SharePoint → Settings → add an application: `<graph-client-id>`, a quota
    multiplier from 2 to 10, and the billing policy.

If it does not work:

| What you see | Cause | Fix |
| --- | --- | --- |
| Admin → Health still says `token acquired (managed identity)` | the settings went to another slot, or the slot was not restarted | check the slot's settings, restart it |
| `graph` check: `missing GRAPH_CLIENT_ID, GRAPH_CLIENT_CERTIFICATE or TENANT_ID` | one of them is empty on that slot | step 7 |
| `graph` check: `client certificate: token request failed, see the server log`, and the slot's Log stream says `GRAPH_CLIENT_CERTIFICATE must hold the private key and the certificate in PEM …` | the value is cut off, holds only one of the two files, or is a PFX; the rest of the message says which | step 7 again with both files |
| the same check, and the log has `AADSTS700027` | the certificate in the setting is not one uploaded to this app registration | step 6, or redo 5 to 7 |
| the same check, and the log has `AADSTS700016` | `GRAPH_CLIENT_ID` or `TENANT_ID` is not this registration or tenant | correct the setting |
| health is fine, a run fails with 403 `Authorization_RequestDenied` or "Insufficient privileges" | a Graph permission is missing or not granted | steps 2 and 4; grants take a few minutes, then restart the slot |
| a SharePoint module fails with 401 or 403 while the OneDrive crawl works | `Sites.FullControl.All` is missing, not granted, or was added under Microsoft Graph instead of SharePoint | steps 3 and 4, then restart the slot |
| SharePoint answers `Unsupported app only token` | the slot signs in with a client secret | `GRAPH_AUTH_TYPE=clientCertificate` and the certificate |

The `AADSTS` codes are Microsoft's; the first real sign-in with this option had not been made
when this was written, so treat the table as what to expect.

Keeping it:

- **Step 7 again.** [07-appsettings.ps1](scripts/setup/07-appsettings.ps1) leaves a slot's
  `GRAPH_AUTH_TYPE` alone when it is not the managed identity. Pasting the step 7 JSON over the
  whole list by hand does not: it puts `managedSystemIdentity` back and removes the other two.
- **One registration or several.** One app registration used by several slots, or by a slot and
  local development, is one application to Microsoft: they share one throttling allowance, and
  once it is registered for service prioritization the requests of all of them above the regular
  limits are billed. A registration per environment keeps them apart.
- **Expiry.** The certificate expires after 365 days. The server warns in its log from 30 days
  before; after that token requests fail and Admin → Health says so. Repeat steps 5 to 7 (or
  run the script with `-RenewCertificate`), then delete the old certificate from the registration.
- **Going back.** Set `GRAPH_AUTH_TYPE` to `managedSystemIdentity` on the slot and restart it.
  The slot's identity keeps its grants from step 9 throughout.

#### For local development

A local server cannot use a managed identity, so it signs in as the app registration. Do steps 1,
2 and 4 above (name it `SurgeRunner Graph (dev)` if it is only for development), then one of:

- **A client secret, Graph only.** Certificates & secrets → Client secrets → New client secret →
  Add, and copy the **Value** at once (it is shown once; the Secret ID is not the secret). In
  `.env`:

  ```bash
  GRAPH_AUTH_TYPE=clientSecret
  GRAPH_CLIENT_ID=<graph-client-id>
  GRAPH_CLIENT_SECRET=<the secret value>
  ```

  SharePoint REST does not accept app-only tokens obtained with a secret, so the modules that use
  it (site admin, site inventory, principal access, the OneDrive report's sharing link dates) do
  not run. The same three settings work on a slot, with the same limit.
- **A certificate, everything.** Also do steps 3, 5 and 6, then in `.env`:

  ```bash
  GRAPH_AUTH_TYPE=clientCertificate
  GRAPH_CLIENT_ID=<graph-client-id>
  GRAPH_CLIENT_CERTIFICATE=<the base64 line from step 7>
  ```

Either way the credential can read every OneDrive in the tenant: keep it in `.env` only.

## 10. GitHub: the deployment identity, secrets and environments

**Script:** [10-github-deploy-identity.ps1](scripts/setup/10-github-deploy-identity.ps1) does this step.

The workflows sign in to Azure with OpenID Connect: GitHub mints a short-lived token for a
workflow run, Entra trusts that token for one app registration, and that app registration may
only deploy to the web app. No password, key or publish profile is stored in GitHub, and the
customer can revoke access by deleting the federated credential.

1. Entra → App registrations → New registration: name `SurgeRunner GitHub deploy`, single tenant,
   no redirect URI. Write down its Application (client) ID → `<deploy-client-id>`.
2. On it, Certificates & secrets → **Federated credentials** → Add credential → scenario
   "GitHub Actions deploying Azure resources": Organization `<owner>`, Repository `<repo>`,
   Entity type **Environment**, Environment name `dev`, Name `github-dev`. Add two more for
   `staging` and `production`. The Organization box is just the owner half of the repository
   path: a personal account's username goes there, and GitHub issues the same token for a user
   as for an organization. Entra matches the repository name case-sensitively; use it exactly as
   GitHub shows it. The result must read subject `repo:<owner>/<repo>:environment:dev`,
   issuer `https://token.actions.githubusercontent.com`, audience `api://AzureADTokenExchange`;
   the "Other issuer" scenario takes those three values directly if the wizard gets in the way.
3. Azure portal → the web app `surgerunner-contoso` → Access control (IAM) → Add role assignment →
   **Website Contributor** → Members: User, group, or service principal → `SurgeRunner GitHub deploy`.
   The slots inherit it. That role can deploy code and swap slots and nothing else.
   If the workflow's Azure sign-in then fails with "No subscriptions found", the identity has no
   role the sign-in can see yet (a missing or still-propagating assignment). one production setup
   resolved it with **Contributor** on the resource group `rg-surgerunner`, which is broader.
4. GitHub → the repository → Settings → Secrets and variables → Actions → New repository secret:
   `AZURE_CLIENT_ID` = `<deploy-client-id>`, `AZURE_TENANT_ID` = `<tenant-id>`,
   `AZURE_SUBSCRIPTION_ID` = `<subscription-id>` (Azure portal → Subscriptions).
5. GitHub → Settings → Environments → New environment, three times: `dev`, `staging`, `production`.
   Nothing to tick on them. A merge into `main` only deploys `staging`; production changes only
   when someone runs **Swap staging into production** by hand (step 11.3). That manual run is the
   release approval, because required reviewers are not available for a private repository on
   GitHub Free. Anyone with write access can start it, so give write access only to people you
   trust to release.

The script does 1 to 3 and prints the values for 4; with `-SetGitHubSecrets` and a signed-in
GitHub CLI it does 4 and 5 as well.

What runs when:

| Branch | Workflow | What happens |
| --- | --- | --- |
| pull request | PR checks | install, build, typecheck, tests |
| push to `develop` | Deploy dev slot | build and test, deploy the zip to the `dev` slot, wait for `/server/ready` |
| push to `main` | Deploy staging (from main) | build and test, deploy to `staging`, wait for `/server/ready`. Production is not touched |
| by hand, on `main` | Swap staging into production | type `swap` to confirm, check staging is ready, swap staging into production, verify production |

## 11. First deployment and smoke test

1. GitHub → Actions → **Deploy dev slot** → Run workflow (or push to `develop`). The `build` job
   runs the tests; the `deploy` job signs in, uploads and waits for readiness.
2. Open `https://<dev-host>/server/ready` (expect 200), then sign in to `https://<dev-host>` as a
   member of the admin group and open Admin → Health (`/server/health` needs an admin's token, so
   opening it directly in the browser answers 401). Health lists `cosmos`, `graph`, `lake`, `duckdb` and `settings`; anything not `ok` names what
   is missing (usually a role assignment from step 8 still propagating, or step 9 not run yet). If
   `/server/ready` stays 503 the site never finished starting: the slot's Log stream has the
   `[Startup] Initialization failed` line with the cause.
3. Merge `develop` into `main` → **Deploy staging (from main)** deploys to staging. Check
   Admin → Health on `https://<staging-host>` and click through the staging site.
4. Release: GitHub → Actions → **Swap staging into production** → Run workflow → branch `main`,
   type `swap` → Run. It checks staging is ready, swaps, and verifies
   `https://<prod-host>/server/ready`. To roll back, run it again: a swap exchanges the slots, so
   the previous production build waits on staging until the next merge into `main`.

### 11, without GitHub: install from a package link

If you received a SurgeRunner package link instead of a repository, skip step 10 and items 1 to 4
above. The link is a read-only download of one release, for example
`https://<storage>.blob.core.windows.net/releases/surgerunner-0.1.18.zip?sv=...`.

1. Azure Cloud Shell (Bash or PowerShell), signed in as Owner of the resource group or Website
   Contributor on the web app:

   ```bash
   az webapp deploy -g <resource-group> -n <web-app-name> --type zip --src-url "<package link>"
   ```

   App Service downloads the package once and keeps its own copy, so the link can expire
   afterwards. Add `--slot dev` to try a release on the dev slot first.
2. Open `https://<prod-host>/server/ready` (expect 200 within a few minutes), then go on with
   step 12 on the production host.
3. To update, run the same command with the next release's link. To roll back, run it with the
   previous link.

## 12. First sign-in and first run

1. Open `https://<dev-host>`, sign in as a member of `SurgeRunner Admins`, accept the consent
   prompt for `access_as_user`. "Not an admin" means the group lookup failed: check `ADMIN_GROUP_ID`
   and that step 9 ran.
2. Admin → Health: everything green. Admin → App settings: review Graph concurrency and unit
   concurrency (start low on P0v3).
3. Runs → Start run → **OneDrive report**. Watch the units progress; the Explore page reads the
   results when the run completes.
4. Admin → Scheduled jobs: enable the modules you want on a schedule (the OneDrive report defaults
   to Sunday 03:00 in `JOB_TIMEZONE` and crawls every OneDrive) when you are ready for weekly runs. Only sites with `JOBS_ENABLED=true` run schedules, so production
   and dev can, staging never does.

## Later

- **Restrict the site to your own addresses** (optional): App Service access restrictions, per
  slot, preferably with the Advanced tool site left open for deployments. Steps and what the
  deploy workflows do about it (`scripts/wait-ready.sh`, `scripts/deploy-access.sh` for a
  restricted Advanced tool site): [deploy-repo/README.md](../README.md),
  "Optional: restrict the site to your network".

- **Power BI:** the dataset, workspace and refresh are set up from
  powerbi/README.md once a run has published `latest/` (any OneDrive report run, even for one user, does).
- **Hardening:** VNet integration and private endpoints for Storage and Cosmos; disable Cosmos
  local authentication once no developer needs the key.
- **Scale:** a second App Service with `APP_ROLE=worker` runs the engine apart from the UI
  (ADR-001).
- **Bicep:** [bicep/README.md](bicep/README.md) covers the button and the one-command path for
  steps 2 to 10. The app and the deploy workflows assume nothing about how the resources were
  created, so any path is fine, and a manual setup can be moved under the template later (same
  names, same settings).
