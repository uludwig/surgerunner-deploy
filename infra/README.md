# Infrastructure

SurgeRunner runs on one Linux App Service (production plus `dev` and `staging` slots), Cosmos DB
serverless, an ADLS Gen2 data lake and Application Insights, signed in through Entra ID. Setting
that up in a tenant is a one-time job.

## Install / Setup instructions

Pick one path. Each one does the same twelve setup steps from [MANUAL_SETUP.md](MANUAL_SETUP.md)
and ends with the same App Service, data lake and Cosmos DB; they differ in what creates the
Azure resources and in what deploys the code afterwards.

| If you want to | Path | Follow |
| --- | --- | --- |
| create Azure with PowerShell from Cloud Shell, deploy with GitHub Actions | **Scripts** (the usual path) | [the scripted install below](#scripted-install) |
| create Azure with a Bicep template, deploy with GitHub Actions | **Bicep** | [bicep/README.md](bicep/README.md), steps 1 to 6 |
| create Azure and deploy with Harness pipelines | **Harness** | [harness/README.md](harness/README.md), steps 1 to 8 |
| create Azure with Bicep or the scripts, deploy with Harness | **Bicep + Harness deployments** | [bicep/README.md](bicep/README.md) steps 1 to 4 (or the scripts, steps 1 to 9), then [harness/README.md](harness/README.md) step 3 without the provision secret and pipeline, and steps 6 to 8; no Owner identity is kept in Harness |
| click through the portal | **By hand** | [MANUAL_SETUP.md](MANUAL_SETUP.md), top to bottom |

Before any of them: you need Owner on the subscription (or resource group), a Global
Administrator for steps 1 and 9 and for the deploy identity, and admin rights on the GitHub
repository. The Harness path also needs a Harness account with a project admin. Which step each
path leaves to you: [the setup steps, and who does each one](#the-setup-steps-and-who-does-each-one).

**Harness** is the path for a team that already ships with Harness: a Harness pipeline deploys
[azure.bicep](bicep/azure.bicep) (setup steps 3 to 8, with a `what-if` preview and an approval),
and Harness pipelines deploy `develop` to the `dev` slot, `main` to `staging`, and swap staging
into production after a second person approves. The GitHub deploy workflows are switched off;
pull request checks stay on GitHub. The pipelines are written from the Harness and Azure
documentation and have not run against a Harness account yet, so expect the first install to
fix a detail or two.

### Scripted install

> The PowerShell scripts in [scripts/setup](scripts/setup/), run from Azure Cloud Shell, with
> [MANUAL_SETUP.md](MANUAL_SETUP.md) as the step-by-step guide beside them. Plan about 20 minutes
> with the scripts, or about an hour doing every step in the portal.

1. **Check who you are.** You need Owner on the subscription (or resource group), a Global
   Administrator for steps 1, 9 and 10, and admin rights on the GitHub repository.
2. **Make the decisions** at the top of [MANUAL_SETUP.md](MANUAL_SETUP.md#manual-setup-start-to-finish)
   (region, resource group, web app name, plan size, Node runtime).
3. **Open [Azure Cloud Shell](https://shell.azure.com)** in PowerShell and clone the repository:

   ```powershell
   git clone https://github.com/uludwig/surgerunner-deploy.git surgerunner
   cd surgerunner/infra/scripts/setup
   ```

4. **Set your names** in [config.ps1](scripts/setup/config.ps1) (`code config.ps1`). The defaults
   match the decisions table.
5. **Run steps 1 to 10** with [setup.ps1](scripts/setup/setup.ps1):

   ```powershell
   ./setup.ps1                      # all ten steps, then the filled-in worksheet
   ./setup.ps1 -SetGitHubSecrets    # same, and step 10 also writes the GitHub secrets and environments
   ./setup.ps1 -Steps 7,8           # or only some steps; each one is safe to run again
   ```

   What each script does and the role it needs:
   [MANUAL_SETUP.md, Scripted path](MANUAL_SETUP.md#scripted-path).
6. **Finish by hand:**
   [step 11, first deployment and smoke test](MANUAL_SETUP.md#11-first-deployment-and-smoke-test),
   and [step 12, first sign-in and first run](MANUAL_SETUP.md#12-first-sign-in-and-first-run).

Optional, later: a slot can read the tenant as an app registration with a certificate instead of
its managed identity, which Microsoft's SharePoint service prioritization needs. One script per
slot, [graph-app-registration.ps1](scripts/setup/graph-app-registration.ps1), or by hand:
[MANUAL_SETUP.md, 9a](MANUAL_SETUP.md#9a-optional-an-app-registration-instead-of-the-managed-identity).

Prefer the portal? Follow [MANUAL_SETUP.md](MANUAL_SETUP.md) from top to bottom instead of
steps 3 to 5; it does the same ten steps by hand, with the app settings as a paste from
[appsettings/](appsettings/).

## The setup steps, and who does each one

The setup is twelve numbered steps, defined once in [MANUAL_SETUP.md](MANUAL_SETUP.md). Every
path does the same steps; the paths differ only in **who** does each one. "Step 7" means the same
thing in the guide, in the scripts (`07-appsettings.ps1`) and in the templates.

| Step | Portal, by hand | Scripts ([scripts/setup](scripts/setup/)) | Bicep ([bicep/README.md](bicep/README.md)) | Harness ([harness/README.md](harness/README.md)) |
| --- | --- | --- | --- | --- |
| 1. Sign-in app registration | you | `01-entra.ps1` | **you, before** (guide step 1, or run `01-entra.ps1`) | **you, before** (guide step 1, or run `01-entra.ps1`) |
| 1. Admin group | you | `01-entra.ps1` | `main.bicep`, or you pass an existing group | **you, before** (with the sign-in app) |
| 2 to 8. Resource group, lake, Cosmos, monitoring, App Service, app settings, roles | you | `02` to `08` | `azure.bicep` (you create the resource group) | provision pipeline runs `azure.bicep` (you create the resource group and its identity) |
| 6, end. Redirect URIs on the sign-in app | you | `06-appservice.ps1` | **you, after** (one command, bicep/README.md step 4) | **you, after** (one command, harness/README.md step 5) |
| 9. Graph and SharePoint permissions | you | `09-graph-roles.ps1` | `entra.bicep` | **you, after** (`09-graph-roles.ps1` or the guide) |
| 10, items 1 to 3. GitHub deploy identity | you | `10-github-deploy-identity.ps1` | `entra.bicep` | **you**: one command makes the Harness deploy identity, with a certificate instead of federated credentials |
| 10, items 4 and 5. GitHub secrets and environments | you | `10-…ps1 -SetGitHubSecrets` | **you, after** | **you**: Harness project, connector, secrets, triggers; GitHub deploy workflows switched off |
| 11 and 12. First deployment, first sign-in | you | you | you | you (the Harness deploy pipeline) |

The Deploy to Azure button runs the same Bicep from the portal. Its page is the public deploy
repository `uludwig/surgerunner-deploy`, which every release to `main` refreshes with this folder
(docs/DEPLOY_REPO.md).

| | Deploy to Azure button | Bicep from a shell | Harness | Manual or scripted |
| --- | --- | --- | --- | --- |
| For | customers, or anyone who prefers the portal | a team that deploys with GitHub Actions and wants Azure as one template | a team that already ships with Harness | the record of every resource; step-by-step in the portal, or the same steps as PowerShell scripts |
| Follow | [deploy-repo/README.md](../README.md) (published as the public deploy repository's README) | [bicep/README.md](bicep/README.md) | [harness/README.md](harness/README.md) | [MANUAL_SETUP.md](MANUAL_SETUP.md), with [scripts/setup](scripts/setup/) for the scripted path |
| Who | Owner for the button, a Global Administrator for the one Cloud Shell command after it | a Global Administrator who is Owner of the resource group | a Global Administrator who is Owner of the subscription, and a Harness project admin | anyone with Owner; a Global Administrator for steps 1, 9 and 10 |
| Time | about 30 minutes, most of it waiting on Cosmos | about 30 minutes | about an hour (estimate), 15 minutes of it the provision pipeline | about an hour in the portal, or 20 minutes with the scripts |
| By hand | the sign-in app registration and admin group before, redirect URIs and three values to the release team after | the same, plus the GitHub secrets | the sign-in app and admin group, the resource group and two Harness identities with their certificate secrets, redirect URIs, Graph permissions (step 9, one script), the Harness project and triggers | everything, with a paste for the app settings; the scripts leave only the GitHub reviewers, the first deployment and the first sign-in |
| Deploys code with | GitHub Actions | GitHub Actions | Harness pipelines | GitHub Actions |
| Run against Azure | not yet | not end to end | not yet | yes (one production setup) |

Whichever path you take, code never deploys from a laptop: `develop` deploys to the `dev` slot,
`main` to `staging`, and a manual **Swap staging into production** run releases it to production,
from GitHub Actions (.github/workflows) or from the Harness pipelines in
[harness/pipelines](harness/pipelines/).

## What is in this folder

- [bicep/](bicep/): the templates (`azure.bicep` behind the button, `entra.bicep` for the Graph
  and GitHub identity pieces, `main.bicep` for both at once), the portal wizard definition and the
  parameters file. Compiled by the `Infra (Bicep)` workflow on every change and published to the
  public deploy repository `uludwig/surgerunner-deploy` by `publish-deploy-template.yml`, together
  with the rest of this folder (docs/DEPLOY_REPO.md).
- [deploy-repo/README.md](../README.md): the customer-facing instructions with the
  button; the publish workflow makes it the deploy repository's README, and
  [deploy-repo/LICENSE](../LICENSE) its licence.
- [MANUAL_SETUP.md](MANUAL_SETUP.md): the portal walkthrough, which is also the record of every
  resource and setting the template creates.
- [appsettings/](appsettings/): the App Service settings per slot, paste-ready, for the manual
  path; the scripted path applies the same files.
- [harness/](harness/): the Harness path: pipelines (provision, deploy, swap into production),
  triggers and the guide.
- [scripts/setup/](scripts/setup/): setup steps 1 to 10 as idempotent PowerShell
  over the Azure CLI, `config.ps1` for the names, `setup.ps1` to run them in order (Cloud Shell).
- [scripts/grant-graph-app-roles.ps1](scripts/grant-graph-app-roles.ps1): the Microsoft Graph
  permission grant with the Microsoft.Graph PowerShell module (step 9; `scripts/setup/09-graph-roles.ps1`
  does the same with `az rest`, and the template does it itself).
