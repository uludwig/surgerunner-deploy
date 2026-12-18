# Deploy SurgeRunner to Azure

SurgeRunner is a SharePoint and OneDrive analysis and administration app that runs in **your own**
Azure subscription and Microsoft Entra tenant. Your administrators sign in with their work
accounts, and every crawl result stays in your tenant.

This repository sets up the Azure side. It takes about 45 minutes, most of it waiting, and three
people's roles (one person can hold all three). The SurgeRunner application itself is installed
afterwards by your SurgeRunner contact, or by you from a package link they send.

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fuludwig%2Fsurgerunner-deploy%2Fmain%2FmainTemplate.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fuludwig%2Fsurgerunner-deploy%2Fmain%2FcreateUiDefinition.json)

## The whole setup at a glance

| Step | What | Who | Time |
| --- | --- | --- | --- |
| [1](#step-1-create-the-sign-in-app-and-the-admin-group) | Create the sign-in app registration and the admin group | Application Administrator | 5 min |
| [2](#step-2-click-deploy-to-azure) | Click **Deploy to Azure**: every Azure resource, the managed identities and their Azure roles | Owner of the subscription or resource group | 15 min |
| [3](#step-3-grant-the-microsoft-graph-and-sharepoint-permissions) | Run one command: Microsoft Graph and SharePoint permissions | Global Administrator | 2 min |
| [4](#step-4-add-the-redirect-uris) | Add the three site addresses to the sign-in app | Application Administrator | 2 min |
| [5](#step-5-install-the-application) | Install the application | your SurgeRunner contact, or you | 5 min |
| [6](#step-6-sign-in) | Sign in and check health | an admin group member | 5 min |

## What the templates set up for you, and what they don't

SurgeRunner reads your tenant as **its own managed identities**: the App Service has three sites
(production, `dev`, `staging`), and each one gets a system-assigned identity. No passwords,
secrets or keys are created or stored anywhere.

| | Done for you | By |
| --- | --- | --- |
| Azure resources | App Service plan and web app with `dev` and `staging` slots; Cosmos DB (serverless); storage account with hierarchical namespace (the data lake); Log Analytics, Application Insights and a data collection rule for the app's logs; every app setting | step 2 |
| Managed identities | One system-assigned identity per site (three in all) | step 2 |
| Azure roles for the identities | **Storage Blob Data Contributor** on the storage account, **Cosmos DB Built-in Data Contributor** on the Cosmos DB account, **Monitoring Metrics Publisher** on the log rule; nothing else in your subscription | step 2 |
| Microsoft Graph permissions for the identities | Application permissions, read-only: `User.Read.All`, `GroupMember.Read.All`, `Files.Read.All`, `Sites.Read.All`, `Reports.Read.All`. Granted directly, so there is no separate "Grant admin consent" click | step 3 |
| SharePoint permission for the identities | `Sites.FullControl.All` (Office 365 SharePoint Online): for SharePoint calls Graph cannot make (site inventory, permission searches, sharing link dates) and for the module that adds or removes site administrators, which only runs after an administrator confirms it | step 3 |
| Deploy identity (GitHub install only) | An app registration `SurgeRunner GitHub deploy` with **Website Contributor** on this one web app, signed in by short-lived federated tokens from one GitHub repository; no secret | step 3 |

**Not done by the templates**, and covered in the steps below:

- The **sign-in app registration** your users sign in through, and the **admin group** whose members may use SurgeRunner (step 1).
- The sign-in app's **redirect URIs**, which need the site addresses the deployment creates (step 4).

Optional, later: Power BI workspace access for the identities, and moving a site from its managed
identity to an app registration (needed only for SharePoint service prioritization); both are in
[infra/MANUAL_SETUP.md](infra/MANUAL_SETUP.md).

## Before you start

Write these down as you go; later steps ask for them.

| Value | From |
| --- | --- |
| Application (client) ID of the sign-in app | step 1 |
| Object ID of the admin group | step 1 |
| Resource group and web app name | step 2, your choice |
| `step3Command`, `prodHost`, `devHost`, `stagingHost` | step 2, the deployment's **Outputs** |
| `deployClientId`, `tenantId`, `subscriptionId` (GitHub install) or `deployPackageCommand` (package install) | steps 2 and 3, **Outputs** |

Ask your SurgeRunner contact how the application will be installed; step 2 asks:

- **From a GitHub repository.** Your SurgeRunner contact keeps the application in a GitHub
  repository, usually a **private** one set up for your organization, and its GitHub Actions
  deploy each release to your web app. They give you its name as `owner/name`. You do not need
  access to it, and nobody needs a GitHub account in your organization.
- **From a package link.** Each release is a download link to one `.zip` file; whoever has the
  link installs it with one Cloud Shell command.

## Step 1. Create the sign-in app and the admin group

In the [Entra admin center](https://entra.microsoft.com), as an Application Administrator:

1. **Applications → App registrations → New registration.** Name `SurgeRunner`; supported account
   types **Accounts in this organizational directory only**; redirect URI platform
   **Single-page application (SPA)**, value `http://localhost:3001`. **Register.**
2. On its **Overview**, copy the **Application (client) ID**.
3. **Expose an API → Application ID URI → Add**, keep the proposed `api://<client id>`, **Save**.
   Then **Add a scope**: name `access_as_user`, who can consent **Admins and users**, admin consent
   display name `Access SurgeRunner as the signed-in user`, **Add scope**.
4. **Groups → All groups → New group.** Type **Security**, name `SurgeRunner Admins`, add the
   people who will use SurgeRunner as members. **Create**, open it and copy its **Object ID**.
   Only members of this group can open SurgeRunner.

Prefer a script? [infra/scripts/setup/01-entra.ps1](infra/scripts/setup/01-entra.ps1) does the
same from Azure Cloud Shell.

## Step 2. Click Deploy to Azure

Click the **Deploy to Azure** button at the top of this page, signed in as an **Owner** of the
subscription (or of an existing, empty resource group): the template assigns Azure roles, which
needs Owner.

1. **Basics:** subscription; resource group **Create new** (for example `rg-surgerunner`);
   region; name prefix (keep `surgerunner`); web app name, which must be free across
   `azurewebsites.net` (for example `surgerunner-contoso`); plan size (**P1v3** for tenant-wide
   crawls, **P0v3** for a pilot); time zone for schedules.
2. **Entra ID:** paste the Application (client) ID and the admin group's Object ID from step 1.
3. **Application code:** what your SurgeRunner contact told you. **From a GitHub repository (can
   be private)** asks for the repository as `owner/name`, exactly as they wrote it (capital
   letters matter); **From a package link** asks nothing.
4. **Tags:** your organisation's tags, if it requires them. Choose **All resources** in the
   resource column to tag everything the deployment creates, the resource group included. Names
   may contain spaces and values may be empty.
5. **Review + create → Create.** It takes 10 to 15 minutes, mostly Cosmos DB.
6. When it says **Your deployment is complete**, click **Outputs** in the deployment's **left
   menu** (under Overview and Inputs) and copy the values from the table above. The portal's own
   **Next steps** section on that page only offers **Go to resource group**; the command for step 3
   is the `step3Command` output.

If the deployment fails, delete the resource group and start again from the button in a new
browser tab: the portal's **Redeploy** reuses the same group and fails the same way. The usual
cause is a web app name that is already taken.

## Step 3. Grant the Microsoft Graph and SharePoint permissions

1. In the portal, open **Cloud Shell** (the `>_` icon in the top bar) and choose **Bash**. Run
   `az login --use-device-code` and sign in as a **Global Administrator** (or a Privileged Role
   Administrator who is also Owner of the resource group). Cloud Shell's automatic sign-in is not
   enough for the Microsoft Graph part: without the fresh sign-in the command fails with
   `Authorization_RequestDenied: Insufficient privileges` on `graphServicePrincipal`.
2. Paste the `step3Command` value from the Outputs of step 2 and press Enter. It is one
   `az deployment group create ...` command and takes about a minute. For a GitHub install it
   ends by printing its own outputs, among them `deployClientId`; later you find them under the
   resource group → **Deployments** → `surgerunner-entra` → **Outputs**.

It grants the permissions in the table above to the three identities and, for a GitHub install,
creates the deploy identity. To check: Entra admin center → **Enterprise applications** → filter
**Application type: Managed Identities** → open the web app's name → **Permissions** lists the
Microsoft Graph and SharePoint permissions.

## Step 4. Add the redirect URIs

Entra admin center → **App registrations** → `SurgeRunner` → **Authentication** → under
**Single-page application**, **Add URI** three times: `https://<prodHost>`,
`https://<stagingHost>` and `https://<devHost>`, with the values from the Outputs. **Save.**
Without them sign-in stops with `AADSTS900971: No reply address provided`.

**If your tenant does not let users consent to applications** (Enterprise applications →
Consent and permissions → "Do not allow user consent", or consent limited to verified
publishers), approve the sign-in app once for everyone, as an Application Administrator. Still on
the `SurgeRunner` app registration:

1. **API permissions.** `Microsoft Graph → User.Read` (Delegated) is listed by default.
2. **Add a permission → My APIs → `SurgeRunner` → `access_as_user` → Add permissions.**
3. **Grant admin consent for `<your organisation>`** and confirm: both rows show a green tick.

Without this, the first sign-in shows **Approval required** instead of the application. Both
permissions are needed: `User.Read` signs the person in, `access_as_user` lets the page call the
SurgeRunner server as them. Neither gives SurgeRunner access to any data.

## Step 5. Install the application

**GitHub install** (your SurgeRunner contact deploys): send them `deployClientId`, `tenantId`,
`subscriptionId`, the resource group and the web app name. These are identifiers, not secrets:
the deploy identity from step 3 accepts sign-ins only from GitHub Actions runs of that one
repository (private or public), and can only deploy code to this one web app. Your contact puts
them in the repository's settings and runs the first deployment; they tell you when it is done.

**Package install** (you deploy): copy `deployPackageCommand` from the Outputs, replace
`<package link>` with the link you were sent (keep the quotes), and run it in Cloud Shell as Owner
of the resource group:

```bash
az webapp deploy -g <resource group> -n <web app> --type zip --src-url "<package link>"
```

App Service downloads the package once and keeps its own copy, so the link can expire afterwards.
To update later, run the same command with the new release's link.

## Step 6. Sign in

Open `https://<prodHost>` (after a GitHub install, your contact may point you at the dev site
first), sign in as a member of the admin group, accept the consent prompt (there is none after
the admin consent in step 4), and open
**Admin → Health**: every line should be green. `cosmos` or `lake` not ready in the first minutes
is the step 2 role assignments still taking effect, and clears on its own; `graph` not ready means
step 3 has not run. Then **Runs → Start run → OneDrive report** for a first run.

Optional: web app → **Monitoring → Application Insights → Turn on**, select the existing
`<prefix>-ai`, **Apply**, and the same on each slot, for request-level telemetry.

## Optional: restrict the site to your network

Everything in SurgeRunner already needs an Entra sign-in and membership of the admin group. To
also make the site answer only from your own addresses (office, VPN egress), use App Service
**access restrictions**. They cost nothing, work on every plan, and are set **per slot**: a swap
does not carry them, so do the web app and each slot.

Portal: web app → **Networking** → **Public network access** → **Enabled from select virtual
networks and IP addresses**:

1. **Site access and rules → Add**: name (for example `office`), action **Allow**, priority
   `100`, type **IPv4**, your address block in CIDR form (for example `203.0.113.0/24`). One rule
   per block.
2. **Unmatched rule action: Deny.**
3. **Advanced tool site** tab: leave **Use main site rules** unticked and its unmatched rule
   action on **Allow**. Deployments arrive through this second address; it accepts only Azure
   sign-ins with a role on the web app.
4. **Save**, then repeat under **Deployment slots → staging** and **dev**.

Or in Cloud Shell (Bash or PowerShell, one line each; add `--slot staging` and `--slot dev` for
the slots):

```bash
az webapp config access-restriction add -g <resource group> -n <web app> --rule-name office --action Allow --ip-address 203.0.113.0/24 --priority 100
az webapp config access-restriction set -g <resource group> -n <web app> --default-action Deny --use-same-restrictions-for-scm-site false
az webapp config access-restriction show -g <resource group> -n <web app>
```

From outside those addresses the site then answers `403`. The App Service health check is not
affected. With a GitHub install, the deploy and swap workflows check the site after each
deployment: when they meet the `403` they add an Allow rule named `github-runner` for the
runner's own address to that slot and remove it when the check ends (a few minutes; the deploy
identity's role covers it). If you restrict the Advanced tool (SCM) site as well, the deploy
workflows add a rule named `github-runner-deploy` for the runner to it before uploading the
package and remove it right after. With Harness or another runner of your own, allow its
outbound address in step 1 instead.

## Other ways to set up

Every path builds the same resources and identities. [infra/README.md](infra/README.md) compares
them:

- **PowerShell scripts from Azure Cloud Shell**, one script per step, safe to run again:
  [infra/scripts/setup](infra/scripts/setup/), with [infra/MANUAL_SETUP.md](infra/MANUAL_SETUP.md)
  beside them.

  ```powershell
  git clone https://github.com/uludwig/surgerunner-deploy.git surgerunner
  cd surgerunner/infra/scripts/setup
  code config.ps1      # your names; empty web app, storage and Cosmos names are made unique
  ./setup.ps1
  ```

- **Bicep from a shell**, steps 2 and 3 in one command, and it can create the admin group:
  [infra/bicep/README.md](infra/bicep/README.md).
- **Harness pipelines**: [infra/harness/README.md](infra/harness/README.md).
- **By hand in the portal**: [infra/MANUAL_SETUP.md](infra/MANUAL_SETUP.md), top to bottom, with the
  App Service settings to paste from [infra/appsettings](infra/appsettings/).

## Removing SurgeRunner

Delete the resource group, the app registrations `SurgeRunner` (and `SurgeRunner GitHub deploy`
after a GitHub install) and the admin group. Deleting the resource group removes the three managed
identities and every permission granted to them.

## About this repository

The version these files belong to is in [VERSION](VERSION); every release is also a tag (`v0.1.21`
and so on), and the button on a tag's README deploys that release's templates. This repository is
published automatically from each SurgeRunner release and accepts no pull requests; ask your
SurgeRunner contact for help. Terms: [LICENSE](LICENSE).
