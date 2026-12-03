# Deploy SurgeRunner to Azure

SurgeRunner is a SharePoint and OneDrive analysis and administration platform that runs inside
your own Azure subscription and Microsoft Entra tenant: your administrators sign in with their
work accounts and every crawl result stays in your tenant. This repository holds everything needed
to build the Azure side: templates, setup scripts, App Service settings and the step-by-step guide.
The application itself is delivered separately (step 5).

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fuludwig%2Fsurgerunner-deploy%2Fmain%2FmainTemplate.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fuludwig%2Fsurgerunner-deploy%2Fmain%2FcreateUiDefinition.json)

The version these files belong to is in [VERSION](VERSION). Each release is also a tag (`v0.1.18`
and so on): to install the templates of a specific release, open the README on that tag and use
its button.

## What gets created

One resource group, created new, with managed identities only (no account keys or connection
strings in the app):

- App Service (Linux, Node 24) with `dev` and `staging` deployment slots
- Cosmos DB (serverless) with one database per slot
- Storage account with hierarchical namespace (the data lake: `raw`, `curated`, `latest`)
- Log Analytics, Application Insights, and a data collection rule for the server's own logs
- The role assignments the three site identities need on Storage, Cosmos DB and the log rule

Azure bills these resources on your subscription; a P1v3 plan is most of the cost.

## Who you need

| Who | Role | For |
| --- | --- | --- |
| Entra admin | Application Administrator | step 1: the sign-in app registration and the admin group |
| Azure admin | Owner of the subscription or of the resource group | step 2: the template assigns roles |
| Entra admin | Global Administrator (or Privileged Role Administrator) | step 3: Microsoft Graph and SharePoint permissions for the web app's identities |

## Steps

### 1. Entra ID, before you click (5 minutes)

1. Entra admin center → Identity → Applications → **App registrations** → New registration.
   Name `SurgeRunner`, single tenant, redirect URI platform **Single-page application** with
   `http://localhost:3001`. Register.
2. On its Overview copy the **Application (client) ID**; the wizard asks for it.
3. **Expose an API** → Application ID URI → Add → accept the default `api://<client id>` → Save.
   Add a scope named `access_as_user`, admins and users can consent, display name
   "Access SurgeRunner as the signed-in user".
4. Groups → New group: Security, named for example `SurgeRunner Admins`, with the people who may
   use SurgeRunner. Only its members can open the app. Copy its **Object ID**; the wizard asks for it.

Prefer a script? [infra/scripts/setup/01-entra.ps1](infra/scripts/setup/01-entra.ps1) does the same
from Azure Cloud Shell (see [Other ways to install](#other-ways-to-install)).

### 2. Click Deploy to Azure (15 minutes, mostly waiting)

Sign in as Owner of the subscription or of the resource group you pick. Choose the subscription,
a new resource group, a region, the plan size, a web app name that is free on
`azurewebsites.net` (for example `surgerunner-contoso`), and paste the two ids from step 1. On the
**Application code** tab, say how SurgeRunner will be installed:

- **From our SurgeRunner GitHub repository**: you have a private copy of SurgeRunner on GitHub,
  and its deploy workflows install the code. Enter it as `owner/name`.
- **From a package link**: the SurgeRunner publisher sends you a download link per release.

If the deployment fails, delete the resource group and start again from the button in a new
tab: the portal's Redeploy reruns the same parameters into the same group and fails the same way.

### 3. Grant the permissions (2 minutes)

Open the finished deployment's **Outputs** and copy `nextStep`. It is one command. Run it in
**Azure Cloud Shell** (the terminal icon at the top of the portal) signed in as a
**Global Administrator**. It grants the web app's identities these application permissions:

- Microsoft Graph, read-only: `User.Read.All`, `GroupMember.Read.All`, `Files.Read.All`,
  `Sites.Read.All`, `Reports.Read.All`
- SharePoint: `Sites.FullControl.All`, used for the SharePoint calls Graph cannot make (site
  inventory, permission searches, sharing link dates) and by the module that adds or removes site
  administrators, which only runs after an administrator confirms it

For a GitHub install it also creates the identity the deploy workflows use: an app registration
named `SurgeRunner GitHub deploy` that can do nothing in your tenant except deploy code to this one
web app, through short-lived federated tokens, with no secret stored anywhere.

### 4. Redirect URIs (2 minutes)

App registrations → `SurgeRunner` → Authentication → Single-page application → add
`https://<prodHost>`, `https://<stagingHost>` and `https://<devHost>` from the Outputs. Save.

### 5. Install the application

**GitHub install.** In your SurgeRunner repository → Settings → Secrets and variables → Actions:

1. Secrets: `AZURE_CLIENT_ID` = `deployClientId`, `AZURE_TENANT_ID` = `tenantId`,
   `AZURE_SUBSCRIPTION_ID` = `subscriptionId` (all three from the Outputs).
2. Variables: `APP_NAME` = `webAppName` and `RESOURCE_GROUP` = your resource group.
3. Environments: create `dev`, `staging` and `production`.
4. Actions → **Deploy dev slot** → Run workflow. Pushes to `develop` deploy the dev slot, pushes to
   `main` deploy staging, and **Swap staging into production** releases to production.

**Package install.** Copy `deployPackageCommand` from the Outputs, put the package link you were
sent in place of `<package link>`, and run it in Azure Cloud Shell:

```bash
az webapp deploy -g <resource group> -n <web app> --type zip --src-url "<package link>"
```

App Service downloads the package once and keeps its own copy, so the link may expire afterwards.
To update, run the same command with the next release's link.

### 6. First sign-in

Open `https://<prodHost>` (for a GitHub install, the dev host first), sign in as a member of the
admin group, accept the consent prompt, and start a run from **Runs → Start run → OneDrive
report**. Admin → Health shows every dependency green; `cosmos` or `lake` degraded in the first
minutes after the deployment is role propagation and clears on its own.

Optional: web app → Monitoring → Application Insights → Turn on → select the existing
`<prefix>-ai` → Apply, and the same on each slot, for request-level telemetry.

## Other ways to install

Every path builds the same resources. [infra/README.md](infra/README.md) compares them:

- **PowerShell scripts from Azure Cloud Shell**: [infra/scripts/setup](infra/scripts/setup/), with
  [infra/MANUAL_SETUP.md](infra/MANUAL_SETUP.md) as the guide beside them.

  ```powershell
  git clone https://github.com/uludwig/surgerunner-deploy.git surgerunner
  cd surgerunner/infra/scripts/setup
  code config.ps1      # your names; WebAppName '' picks a unique one
  ./setup.ps1
  ```

- **Bicep from a shell**, both templates in one command: [infra/bicep/README.md](infra/bicep/README.md).
- **Harness pipelines**: [infra/harness/README.md](infra/harness/README.md). The provision
  pipeline works from this repository; the deploy pipelines need your SurgeRunner repository.
- **By hand in the portal**: [infra/MANUAL_SETUP.md](infra/MANUAL_SETUP.md), top to bottom, with
  the App Service settings to paste from [infra/appsettings](infra/appsettings/).

## Removing SurgeRunner

Delete the resource group, the app registrations (`SurgeRunner`, and `SurgeRunner GitHub deploy`
for a GitHub install) and the admin group. Nothing else is left behind.

## About this repository

It is published automatically from each SurgeRunner release and accepts no pull requests. Ask the
SurgeRunner publisher for help with an installation. See [LICENSE](LICENSE) for the terms.
