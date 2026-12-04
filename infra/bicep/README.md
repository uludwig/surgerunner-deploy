# Bicep: what it does, what is left for you

The setup steps are numbered once, in [MANUAL_SETUP.md](../MANUAL_SETUP.md), which does them all
by hand in the portal. On the Bicep path you do a few of them yourself and one deployment does the
rest. In order:

1. **You do:** create the sign-in app registration (setup step 1).
   [How](#1-you-do-the-sign-in-app-registration)
2. **You do:** fill in the parameters file. [How](#2-you-do-the-parameters)
3. **Run Bicep, which does setup steps 2 to 9** (resource group, lake, Cosmos DB, monitoring,
   App Service and slots, app settings, role assignments, Graph and SharePoint permissions), plus
   the admin group and the GitHub deploy identity (step 10, items 1 to 3).
   [How](#3-run-bicep-setup-steps-2-to-9)
4. **You do:** add the site addresses as redirect URIs on the sign-in app (end of setup step 6).
   [How](#4-you-do-the-redirect-uris)
5. **You do:** the GitHub secrets and environments (setup step 10, items 4 and 5).
   [How](#5-you-do-the-github-secrets-and-environments)
6. **You do:** the first deployment and the first sign-in (setup steps 11 and 12).
   [How](#6-you-do-the-first-deployment-and-first-sign-in)

For the same steps on the script path and the portal path, see
[who does which step](../README.md#the-setup-steps-and-who-does-each-one).

**Deploying with Harness instead of GitHub Actions?** Do steps 1 to 4 here, skip step 5, then
follow [harness/README.md](../harness/README.md) step 3 (without the provision secret and
pipeline) and steps 6 to 8. Or let Harness run this template too: the whole
[Harness path](../harness/README.md) replaces this page.

## The Bicep path, step by step

Run everything in [Azure Cloud Shell](https://shell.azure.com) (Bash), as a Global Administrator
who is also Owner of the subscription or resource group, after `az login --use-device-code`: the
Microsoft Graph resources need a fresh interactive sign-in, and with Cloud Shell's automatic one
the deployment fails with `Authorization_RequestDenied` on the Graph service principal. On a resource group the scripts already
built, read [Running it on a setup the scripts built](#running-it-on-a-setup-the-scripts-built)
first.

### 1. You do: the sign-in app registration

Either follow [MANUAL_SETUP.md step 1](../MANUAL_SETUP.md#1-entra-id-the-sign-in-app-and-the-admin-group),
or run the script for it (it also creates the admin group; then use that group's id in step 2):

```bash
git clone https://github.com/uludwig/surgerunner-deploy.git surgerunner
cd surgerunner
pwsh infra/scripts/setup/setup.ps1 -Steps 1
```

Note the Application (client) ID it prints: `<client-id>`.

### 2. You do: the parameters

Open [main.bicepparam](main.bicepparam) (`code infra/bicep/main.bicepparam`) and set `clientId` to `<client-id>`. Set `adminGroupId` if the group already exists, or list the
first admins' object ids in `adminMemberIds`. Put your organisation's tags in `tags`
([Tags](#tags) below). The other defaults are the names in
[config.ps1](../scripts/setup/config.ps1).

### 3. Run Bicep (setup steps 2 to 9)

About 15 minutes, most of it Cosmos DB:

```bash
az group create -n rg-surgerunner -l westus2
az deployment group create -g rg-surgerunner -f infra/bicep/main.bicep -p infra/bicep/main.bicepparam
az deployment group show -g rg-surgerunner -n main --query properties.outputs -o table
```

### 4. You do: the redirect URIs

The sign-in app must accept the three site addresses. This sets its single-page redirect URIs to the three sites plus local development
(it replaces the list):

```bash
CLIENT_ID=<client-id>
APP_OBJECT_ID=$(az ad app show --id "$CLIENT_ID" --query id -o tsv)
HOSTS=$(az deployment group show -g rg-surgerunner -n main --query "[properties.outputs.prodHost.value, properties.outputs.stagingHost.value, properties.outputs.devHost.value]" -o tsv)
URIS=$(printf '"https://%s",' $HOSTS)
az rest --method PATCH --url "https://graph.microsoft.com/v1.0/applications/$APP_OBJECT_ID" \
  --headers Content-Type=application/json \
  --body "{\"spa\":{\"redirectUris\":[\"http://localhost:3001\",${URIS%,}]}}"
```

### 5. You do: the GitHub secrets and environments

With the GitHub CLI signed in (`gh auth login`), from the same shell:

```bash
out() { az deployment group show -g rg-surgerunner -n main --query "properties.outputs.$1.value" -o tsv; }
gh secret set AZURE_CLIENT_ID       --repo <owner>/<repo> --body "$(out deployClientId)"
gh secret set AZURE_TENANT_ID       --repo <owner>/<repo> --body "$(out tenantId)"
gh secret set AZURE_SUBSCRIPTION_ID --repo <owner>/<repo> --body "$(out subscriptionId)"
for env in dev staging production; do gh api --method PUT "repos/<owner>/<repo>/environments/$env" --silent; done
```

Or by hand: [MANUAL_SETUP.md step 10](../MANUAL_SETUP.md#10-github-the-deployment-identity-secrets-and-environments),
items 4 and 5, with the values from step 3's outputs.

### 6. You do: the first deployment and first sign-in

GitHub → Actions → **Deploy dev slot** → Run workflow, then
[MANUAL_SETUP.md step 11](../MANUAL_SETUP.md#11-first-deployment-and-smoke-test) and
[step 12](../MANUAL_SETUP.md#12-first-sign-in-and-first-run).

## The templates

| File | Setup steps it does | Who runs it |
| --- | --- | --- |
| [azure.bicep](azure.bicep) | 3 to 8: storage, Cosmos (3 databases, 8 containers each), monitoring (Log Analytics, Application Insights, and the log table, data collection endpoint and rule the server ships its own log lines through), App Service with slots and settings, identities and role assignments (lake, Cosmos DB, Monitoring Metrics Publisher on the log rule). Plain ARM, no extensions, so it works behind the portal button. | anyone with Owner on the resource group |
| [entra.bicep](entra.bicep) | 9, and items 1 to 3 of 10: the Microsoft Graph and SharePoint role grants and the GitHub deployment identity with federated credentials and Website Contributor, through the Microsoft Graph Bicep extension ([bicepconfig.json](bicepconfig.json)). | a Global Administrator |
| [main.bicep](main.bicep) | both of the above in one deployment, plus the admin group when none is given. | a Global Administrator who is also Owner |

[createUiDefinition.json](createUiDefinition.json) is the portal wizard for `azure.bicep`
(Basics: names, plan size, time zone; Entra ID: the two ids; After deployment: what to do next).

**The Deploy to Azure button** runs `azure.bicep` from the portal for customers, then prints one
Cloud Shell command (its `step3Command` output, which is `entra.bicep`). The steps left for the
customer are the same as above; [../deploy-repo/README.md](../../README.md) is their
copy of this page. The button fetches the compiled templates from the public deploy repository
`uludwig/surgerunner-deploy` (docs/DEPLOY_REPO.md). Its **Application
code** tab sets `codeDelivery`: `github` (the next step also creates the GitHub deploy identity for
`githubRepository`) or `package` (no deploy identity; the `deployPackageCommand` output installs a
release from a package link, [MANUAL_SETUP.md step 11](../MANUAL_SETUP.md#11-without-github-install-from-a-package-link)).

## Running it on a setup the scripts built

The default names (`plan-surgerunner`, `surgerunnerlake`, `surgerunner-cosmos`,
`surgerunner-law`, `surgerunner-ai`, `surgerunner-dce`, `surgerunner-logs-dcr`, web app
`surgerunner-contoso`) are the ones in `config.ps1`, so a deployment into `rg-surgerunner` updates the
resources in place instead of creating new ones. In [main.bicepparam](main.bicepparam):

1. `clientId`: the sign-in app registration's Application (client) ID (`CLIENT_ID` on any slot).
2. `adminGroupId`: the object id of `surgerunner-admins`. Left empty, the template creates a
   second group: Microsoft Graph Bicep finds groups by `uniqueName`, which the script's group
   does not have.
3. `grantGraphRoles = false` and `createGitHubDeployIdentity = false`: step 9 already granted the
   roles and step 10 made the deploy app; the template would not recognise that app and would
   make a second one.
4. `appRegistrationSites`: every site switched to an app registration (below).
5. Preview first, then deploy:

   ```bash
   az deployment group what-if -g rg-surgerunner -f infra/bicep/main.bicep -p infra/bicep/main.bicepparam
   az deployment group create -g rg-surgerunner -f infra/bicep/main.bicep -p infra/bicep/main.bicepparam
   ```

   In the `what-if` list, expect changes on the sites (the template sets every app setting) and
   nothing to be created except what is missing. If it shows a new plan, storage account or
   Cosmos account, a name in the parameters is wrong: stop there.

What the template changes that the scripts leave alone: it writes the whole app settings list
of each site, so a setting added by hand that is not in [../appsettings/](../appsettings/) is
removed, and it sets the deployment slot settings to the four slot settings plus the four
`GRAPH_*` names. The plan size is not set by the scripts after creation; the template sets it to
`planSku`.

## Managed identity first, app registration when needed

Every site signs in to Graph and SharePoint as its own managed identity
(`GRAPH_AUTH_TYPE=managedSystemIdentity`), with the roles from `entra.bicep` or step 9. That is
the install.

To switch a site to an app registration later (for SharePoint service prioritization, for
example), follow [MANUAL_SETUP.md](../MANUAL_SETUP.md) 9a or run
[graph-app-registration.ps1](../scripts/setup/graph-app-registration.ps1) for that slot. Then add
the site to `appRegistrationSites` (`'prod'`, `'dev'` or `'staging'`) in the parameters you
deploy with. The template reads that site's `GRAPH_AUTH_TYPE`, `GRAPH_CLIENT_ID`,
`GRAPH_CLIENT_CERTIFICATE` and `GRAPH_CLIENT_SECRET` before it updates it and writes them back
unchanged; a site not listed is set to the managed identity. The credential never passes through
the parameters or the deployment outputs.

Use `clientCertificate`, not `clientSecret`, on a slot: SharePoint REST refuses tokens obtained
with a secret, so the site modules and the sharing link dates stop working with one. To go back,
set `GRAPH_AUTH_TYPE=managedSystemIdentity` on the site and take it out of `appRegistrationSites`.

## Tags

`tags` (in `main.bicep`, `azure.bicep` and the button's **Tags** step) puts your organisation's
name-value tags on the resource group and on every Azure resource the template creates: the App
Service plan, the web app and its `dev` and `staging` slots, the storage account, the Cosmos DB
account, the Log Analytics workspace, Application Insights, and the data collection endpoint and
rule. Names may contain spaces and a value may be empty:

```bicep
param tags = {
  Application: 'SurgeRunner'
  Department: 'IT'
  'IT Owner': 'Jane Doe'
  Compliance: 'Non-GxP'
  QualysAgent: ''
  RPO: '24'
}
```

From the command line without a parameter file: `-p tags='{"Application": "SurgeRunner", "IT Owner": "Jane Doe"}'`.
`tagsByResource` adds tags for one resource type only, keyed by type, for example
`{ 'Microsoft.Web/sites': { Tier: 'web' } }`; that is the shape the button's Tags step returns.

- A redeployment sets each resource's tags to exactly these, so a tag added in the portal
  afterwards is removed; keep the list in the parameters. The resource group is the exception:
  it keeps the tags it has and gets these added (or changed).
- Not tagged: what lives inside a resource (Cosmos DB databases and containers, the lake
  containers, the log table) and the role assignments, none of which the portal shows tags for;
  and the Entra objects (sign-in app, admin group, deploy app, Graph permission grants), which
  cannot carry Azure tags at all.
- A tag that names one resource (such as `Name`) can only be set per type with `tagsByResource`,
  or by hand afterwards with the caveat above.
- The setup scripts take the same list as `Tags` in [config.ps1](../scripts/setup/config.ps1)
  and tag the same resources; they add to a resource's tags instead of replacing them.

## Changing the templates

- A new app setting goes into `azure.bicep` (`commonAppSettings`), `../appsettings/*.json` and
  MANUAL_SETUP.md step 7 together.
- A new Cosmos container goes into `azure.bicep` (`cosmosContainers`), `shared/src/constants`
  and MANUAL_SETUP.md step 4 together; partition keys never change once created.
- A new Graph permission goes into `entra.bicep` (`graphAppRoles`),
  `../scripts/setup/common.ps1` (`$Script:GraphAppRoles`, used by `09-graph-roles.ps1` and
  `graph-app-registration.ps1`) and `../scripts/grant-graph-app-roles.ps1` together.
- A new resource name goes into `azure.bicep` as a parameter with the default from
  `../scripts/setup/config.ps1`.
- Deployments are idempotent: rerunning a template with the same parameters changes nothing.

## If a deployment fails

| Symptom | Cause and fix |
| --- | --- |
| `AuthorizationFailed` on a role assignment | the deployer is not Owner of the resource group |
| `Authorization_RequestDenied` from Microsoft Graph | the deployer is not a Global Administrator; use one, or set `grantGraphRoles` and `createGitHubDeployIdentity` to `false` and do setup steps 9 and 10 by hand or with `09-graph-roles.ps1` and `10-github-deploy-identity.ps1` |
| web app name already taken | change `webAppName` and `APP_NAME` in both deploy workflows |
| `azure/login` fails in GitHub | the environment name in the workflow, the federated credential and the repository name do not match exactly |
| "Not an admin" after sign-in | the user is not in the admin group, or `ADMIN_GROUP_ID` is wrong |
| Cosmos account left in a failed state | delete the resource group and deploy into a new one; the portal's Redeploy fails the same way |
