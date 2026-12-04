# Harness: what it does, what is left for you

The setup steps are numbered once, in [MANUAL_SETUP.md](../MANUAL_SETUP.md). On the Harness path a
Harness pipeline does setup steps 3 to 8 (it deploys [azure.bicep](../bicep/azure.bicep)), and
Harness pipelines take over the deployments the GitHub Actions workflows do on the other paths:
`develop` to the `dev` slot, `main` to `staging`, and a manual, approved swap of staging into
production. Use it when the team that runs SurgeRunner already ships with Harness.

**Untested.** These pipelines and steps were written from the Harness and Azure documentation and
have not run against a Harness account or Azure yet. The first install on this path is their
first real test; expect to fix a detail or two.

In order:

1. **You do:** the sign-in app registration and the admin group (setup step 1).
   [How](#1-you-do-the-sign-in-app-and-the-admin-group)
2. **You do:** the resource group and the Harness provision identity (setup step 2).
   [How](#2-you-do-the-resource-group-and-the-provision-identity)
3. **You do:** the Harness project, GitHub connector, secret and pipelines.
   [How](#3-you-do-the-harness-project)
4. **Run the provision pipeline, which does setup steps 3 to 8** (lake, Cosmos DB, monitoring,
   App Service and slots, app settings, role assignments).
   [How](#4-run-the-provision-pipeline-setup-steps-3-to-8)
5. **You do:** the redirect URIs and the Graph and SharePoint permissions (end of step 6, and
   step 9). [How](#5-you-do-the-redirect-uris-and-the-graph-permissions)
6. **You do:** the Harness deploy identity and its secret (Harness's version of step 10).
   [How](#6-you-do-the-deploy-identity)
7. **You do:** the triggers, and switch the GitHub deploy workflows off.
   [How](#7-you-do-the-triggers-and-switch-github-deploys-off)
8. **Run the deploy pipeline, then the first sign-in** (setup steps 11 and 12).
   [How](#8-run-the-first-deployment-and-sign-in)

For the same steps on the other paths, see
[who does which step](../README.md#the-setup-steps-and-who-does-each-one).

## The pieces

| File | What it is | Twin on the GitHub path |
| --- | --- | --- |
| [pipelines/provision.yaml](pipelines/provision.yaml) | setup steps 3 to 8: `what-if` of `azure.bicep`, an approval, then the deployment | Cloud Shell `az deployment group create` ([bicep/README.md](../bicep/README.md)) |
| [pipelines/deploy.yaml](pipelines/deploy.yaml) | build, test, zip, deploy one slot, wait for `/server/ready`; slot `dev` only from `develop`, `staging` only from `main` | `deploy-dev.yml`, `deploy-staging.yml` |
| [pipelines/swap-prod.yaml](pipelines/swap-prod.yaml) | approval, check staging is ready, swap staging into production, verify | `swap-prod.yml` |
| [triggers/deploy-dev.yaml](triggers/deploy-dev.yaml), [triggers/deploy-staging.yaml](triggers/deploy-staging.yaml) | start the deploy pipeline on a push to `develop` or `main` | the `on: push` lines |

Every stage runs on **Harness Cloud** (Harness-hosted Linux machines), so no delegate is needed.
Each Azure step signs in with `az login` as an app registration with a certificate held in a
Harness secret; the sign-in is the first five lines of the step, so moving to another sign-in
later ([below](#other-ways-to-sign-in-to-azure)) changes only those lines. Pull request checks
stay on GitHub (`pr-tests.yml`).

## The Harness path, step by step

Run the `az` commands in [Azure Cloud Shell](https://shell.azure.com) (Bash) as a Global
Administrator who is also Owner of the subscription, and the Harness steps in the Harness web app
as a project admin. The names are the defaults from [config.ps1](../scripts/setup/config.ps1);
change them everywhere if yours differ.

### 1. You do: the sign-in app and the admin group

Follow [MANUAL_SETUP.md step 1](../MANUAL_SETUP.md#1-entra-id-the-sign-in-app-and-the-admin-group),
or run its script:

```bash
git clone https://github.com/uludwig/surgerunner-deploy.git surgerunner
cd surgerunner
pwsh infra/scripts/setup/setup.ps1 -Steps 1
```

Write down the Application (client) ID → `<client-id>`, the Directory (tenant) ID →
`<tenant-id>` and the group's Object ID → `<admin-group-id>`.

### 2. You do: the resource group and the provision identity

The provision pipeline assigns roles (step 8), so its identity needs **Owner** on the resource
group, and nothing outside it. This creates the group, the app registration
`SurgeRunner Harness provision`, its certificate and the role in one go:

```bash
az group create -n rg-surgerunner -l westus2
RG_ID=$(az group show -n rg-surgerunner --query id -o tsv)
az ad sp create-for-rbac --name "SurgeRunner Harness provision" --role Owner --scopes "$RG_ID" --create-cert --years 1
```

From its output write down `appId` → `<provision-client-id>`; `fileWithCertAndPrivateKey` is a
PEM file in your home directory with the certificate and its private key. Turn it into one line
for the Harness secret, and write down the subscription:

```bash
base64 -w0 ~/tmp*.pem > provision-cert.b64 && cat provision-cert.b64   # copy the output
az account show --query id -o tsv                                      # <subscription-id>
rm ~/tmp*.pem provision-cert.b64                                        # after step 3
```

Owner can grant itself more on the resource group. If that is too much to keep in Harness, skip
the provision pipeline: run setup steps 2 to 8 with the scripts or Bicep once, delete this
identity, and use Harness only for deployments (steps 5 to 8 below).

### 3. You do: the Harness project

In Harness (app.harness.io):

1. **Project.** Projects → New Project: name `SurgeRunner`, identifier `SurgeRunner`, in the
   `default` organization, with the Continuous Integration module. Another name or organization
   works; then change `orgIdentifier` and `projectIdentifier` at the top of every file in
   [pipelines/](pipelines/) and [triggers/](triggers/) first.
2. **GitHub connector.** Project Settings → Connectors → New Connector → GitHub: name
   `surgerunner_github` (identifier `surgerunner_github`), URL type **Repository**, URL
   `https://github.com/<owner>/<repo>`; credentials: username plus a fine-grained personal
   access token on that repository (Contents read, Webhooks read and write, Metadata read) as a
   new Harness secret, **Enable API access** with the same token; connect through Harness
   Platform. Test the connection.
3. **Secrets.** Project Settings → Secrets → New Secret → Text: name `surgerunner_provision_cert`,
   value the base64 line from step 2. (Step 6 adds `surgerunner_deploy_cert` the same way.)
4. **Pipelines from Git.** Pipelines → Create a Pipeline → **Import From Git**, three times:

   | Name | Git connector | Repository | Branch | YAML path |
   | --- | --- | --- | --- | --- |
   | SurgeRunner provision | `surgerunner_github` | `surgerunner` | `main` | `infra/harness/pipelines/provision.yaml` |
   | SurgeRunner deploy | `surgerunner_github` | `surgerunner` | `main` | `infra/harness/pipelines/deploy.yaml` |
   | SurgeRunner swap staging into production | `surgerunner_github` | `surgerunner` | `main` | `infra/harness/pipelines/swap-prod.yaml` |

   The pipelines stay in Git: a change merged into `main` is what Harness runs next.
5. **Variables.** In each pipeline's Variables, replace the zero GUIDs: `azureTenantId` =
   `<tenant-id>`, `azureSubscriptionId` = `<subscription-id>`, and in **SurgeRunner provision**
   `provisionClientId` = `<provision-client-id>`, `clientId` = `<client-id>`, `adminGroupId` =
   `<admin-group-id>`. Saving writes the values into the YAML in Git (a commit on `main`, or a
   branch and pull request if you choose one). None of them is a secret.
6. **Approvers.** Both Approve stages ask `_project_all_users`. To limit releases, make a user
   group (Project Settings → Access Control → User Groups) and put its identifier there instead.

### 4. Run the provision pipeline (setup steps 3 to 8)

Pipelines → **SurgeRunner provision** → Run → branch `main`. About 15 minutes, most of it
Cosmos DB:

1. **Preview** prints the `what-if` list. On a new resource group everything is a create. On one
   the scripts already built, expect changes on the sites and nothing else created except what is
   missing; a new plan, storage account or Cosmos account means a name is wrong, so reject.
   [Running it on a setup the scripts built](../bicep/README.md#running-it-on-a-setup-the-scripts-built)
   explains what the template changes that the scripts leave alone.
2. **Approve**, then **Deploy** runs it and prints the outputs: `prodHost`, `stagingHost`,
   `devHost` (the worksheet's `<prod-host>` and so on) and the three principal ids.

The pipeline deploys under the name `surgerunner-azure`, so the commands below read its outputs.
A slot switched to an app registration (MANUAL_SETUP.md 9a) goes into the `appRegistrationSites`
variable as JSON, for example `["dev"]`, so a later run keeps its sign-in. Your organisation's tags go
into the `tags` variable as a JSON object, for example
`{"Application": "SurgeRunner", "IT Owner": "Jane Doe"}`: the resource group and every resource
the template creates get them ([bicep/README.md](../bicep/README.md#tags)).

### 5. You do: the redirect URIs and the Graph permissions

Back in Cloud Shell as the Global Administrator. The redirect URIs (end of setup step 6; this
replaces the list with the three sites plus local development):

```bash
CLIENT_ID=<client-id>
APP_OBJECT_ID=$(az ad app show --id "$CLIENT_ID" --query id -o tsv)
HOSTS=$(az deployment group show -g rg-surgerunner -n surgerunner-azure --query "[properties.outputs.prodHost.value, properties.outputs.stagingHost.value, properties.outputs.devHost.value]" -o tsv)
URIS=$(printf '"https://%s",' $HOSTS)
az rest --method PATCH --url "https://graph.microsoft.com/v1.0/applications/$APP_OBJECT_ID" \
  --headers Content-Type=application/json \
  --body "{\"spa\":{\"redirectUris\":[\"http://localhost:3001\",${URIS%,}]}}"
```

The Graph and SharePoint permissions of the three site identities (setup step 9):

```bash
pwsh infra/scripts/setup/setup.ps1 -Steps 9
```

or by hand: [MANUAL_SETUP.md step 9](../MANUAL_SETUP.md#9-microsoft-graph-application-permissions).

### 6. You do: the deploy identity

Harness's version of setup step 10: an app registration `SurgeRunner Harness deploy` with
**Website Contributor** on the web app only (deploy code and swap slots; the slots inherit it),
and a certificate instead of GitHub's federated credentials:

```bash
WEB_ID=$(az webapp show -g rg-surgerunner -n surgerunner-contoso --query id -o tsv)
az ad sp create-for-rbac --name "SurgeRunner Harness deploy" --role "Website Contributor" --scopes "$WEB_ID" --create-cert --years 1
base64 -w0 ~/tmp*.pem > deploy-cert.b64 && cat deploy-cert.b64   # copy the output
rm ~/tmp*.pem deploy-cert.b64                                    # after the secret is saved
```

Write down `appId` → `<deploy-client-id>`. In Harness: Project Settings → Secrets → New Secret →
Text: name `surgerunner_deploy_cert`, value the base64 line. In **SurgeRunner deploy** and
**SurgeRunner swap staging into production**, set the variable `deployClientId` to
`<deploy-client-id>`.

If a run's `az account set` then says the subscription is not found, the identity has no role
the sign-in can see yet (a missing or still-propagating assignment), the same symptom as
"No subscriptions found" on GitHub
([MANUAL_SETUP.md step 10](../MANUAL_SETUP.md#10-github-the-deployment-identity-secrets-and-environments),
item 3). Wait a few minutes; one production GitHub setup resolved it with Contributor on the resource
group, which is broader.

### 7. You do: the triggers, and switch GitHub deploys off

1. Pipelines → **SurgeRunner deploy** → Triggers → New Trigger → GitHub → YAML view: paste
   [triggers/deploy-dev.yaml](triggers/deploy-dev.yaml), Create. Again with
   [triggers/deploy-staging.yaml](triggers/deploy-staging.yaml). Harness registers the webhook on
   the repository through the connector's API access.
2. Only one system may deploy, or every push deploys twice. In GitHub → Actions, open
   **Deploy dev slot**, **Deploy staging (from main)** and **Swap staging into production**, and
   on each choose ⋯ → **Disable workflow**. Or, with the GitHub CLI:

   ```bash
   for wf in deploy-dev.yml deploy-staging.yml swap-prod.yml; do gh workflow disable "$wf" --repo <owner>/<repo>; done
   ```

   **PR checks** and **Infra (Bicep)** stay on. To go back to GitHub, enable the three workflows
   and disable the two Harness triggers.

### 8. Run the first deployment and sign-in

Pipelines → **SurgeRunner deploy** → Run → branch `develop`, slot `dev` (or push to `develop`).
Then [MANUAL_SETUP.md step 11](../MANUAL_SETUP.md#11-first-deployment-and-smoke-test) and
[step 12](../MANUAL_SETUP.md#12-first-sign-in-and-first-run), reading "Harness pipeline" where
they say "GitHub workflow":

| GitHub path | Harness path |
| --- | --- |
| push to `develop`: Deploy dev slot | push to `develop`: SurgeRunner deploy, slot `dev` |
| push to `main`: Deploy staging (from main) | push to `main`: SurgeRunner deploy, slot `staging` |
| Swap staging into production, by hand, type `swap` | SurgeRunner swap staging into production, by hand, then a second person approves |

The release approval is real here: the swap waits in **Approve** for someone in the approver
group, and the person who started the run cannot approve it (`disallowPipelineExecutor`).

## Other ways to sign in to Azure

The certificate works on any Harness account today, with nothing to run. It is a credential:
it expires after a year (`--years 1`); renew it with
`az ad sp credential reset --id <deploy-client-id> --create-cert` and replace the secret. Two
ways avoid a stored credential, both needing a Harness delegate you run, which the pipelines
then use instead of Harness Cloud:

- **OIDC (workload identity federation).** An Azure connector with OIDC authentication; Entra
  trusts Harness's token through a federated credential on the deploy app registration (issuer
  `https://app.harness.io/ng/api/oidc/account/<harness-account-id>`, audience
  `api://AzureADTokenExchange`). Harness Support must turn on the feature flag
  `CDS_AZURE_OIDC_AUTHENTICATION`, and the subject the token carries should be checked on a real
  token before the credential is written. See Harness's
  [Azure connector](https://developer.harness.io/harness-platform/use-harness-platform/connectors/cloud-providers/add-a-microsoft-azure-connector)
  page.
- **A delegate inside Azure with a managed identity.** The delegate's own identity holds
  Website Contributor, and `az login --identity` replaces the certificate lines.

Neither is set up here; ask when one is wanted.
