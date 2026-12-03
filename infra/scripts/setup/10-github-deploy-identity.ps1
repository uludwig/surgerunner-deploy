<#
.SYNOPSIS
  Step 10 of infra/MANUAL_SETUP.md: the GitHub Actions deployment identity (Azure side), and optionally the GitHub secrets and environments.

.DESCRIPTION
  Creates the "SurgeRunner GitHub deploy" app registration, one federated credential per GitHub
  environment (dev, staging, production), and gives it Website Contributor on the web app only.
  No secret is created: GitHub mints a short-lived token per run and Entra trusts it.

  Prints the three values for the GitHub repository secrets. With -SetGitHubSecrets and a
  signed-in GitHub CLI (`gh auth login`), it also sets the secrets and creates the environments.
  Production is released by running the swap-prod.yml workflow by hand (MANUAL_SETUP.md step 11).
#>
param(
  [switch] $SetGitHubSecrets
)
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 10 'GitHub: the deployment identity, secrets and environments'

if (-not $Config.GitHubRepository) {
  Write-Host '  GitHubRepository is empty in config.ps1: no deploy identity (install from a package link instead, MANUAL_SETUP.md step 11).' -ForegroundColor Yellow
  return
}
if ($Config.GitHubRepository -notmatch '^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$') { throw "GitHubRepository in config.ps1 must be owner/name, not '$($Config.GitHubRepository)'." }

$apps = Invoke-AzList ad app list --display-name $Config.DeployAppName --query "[?displayName=='$($Config.DeployAppName)']"
if ($apps.Count -gt 1) { throw "More than one app registration is named '$($Config.DeployAppName)'." }
if ($apps.Count -eq 1) {
  $app = $apps[0]
  Write-Kept "app registration '$($Config.DeployAppName)' (client id $($app.appId))"
} else {
  $app = Invoke-Az ad app create --display-name $Config.DeployAppName --sign-in-audience AzureADMyOrg
  Write-Created "app registration '$($Config.DeployAppName)' (client id $($app.appId))"
}

$servicePrincipals = Invoke-AzList ad sp list --filter "appId eq '$($app.appId)'"
if ($servicePrincipals.Count -eq 1) {
  $servicePrincipal = $servicePrincipals[0]
  Write-Kept 'its service principal'
} else {
  $servicePrincipal = Invoke-Az ad sp create --id $app.appId
  Write-Created 'its service principal'
}

# One federated credential per GitHub environment. The subject must match the
# repository name exactly as GitHub shows it (case-sensitive).
$credentials = Invoke-AzList ad app federated-credential list --id $app.id
foreach ($environment in $Config.GitHubEnvironments) {
  $subject = "repo:$($Config.GitHubRepository):environment:$environment"
  if (@($credentials | Where-Object { $_.subject -eq $subject }).Count -gt 0) {
    Write-Kept "federated credential for environment $environment"
    continue
  }
  $file = ConvertTo-JsonFile @{
    name        = "github-$environment"
    issuer      = $Script:Ids.GitHubIssuer
    subject     = $subject
    audiences   = @($Script:Ids.GitHubAudience)
    description = "GitHub Actions, $($Config.GitHubRepository), environment $environment"
  }
  try {
    Invoke-AzQuiet ad app federated-credential create --id $app.id --parameters "@$file"
  } finally {
    Remove-Item $file -ErrorAction SilentlyContinue
  }
  Write-Created "federated credential github-$environment ($subject)"
}

# Website Contributor on the web app only: deploy code and swap slots, nothing else. Slots inherit it.
$web = Get-ResourceInGroup 'webapp list' $Config.WebAppName
if (-not $web) { throw "Web app $($Config.WebAppName) not found; run 06-appservice.ps1 first." }
$existing = Invoke-AzList role assignment list --assignee $servicePrincipal.id --scope $web.id --role $Script:Ids.WebsiteContributor
if ($existing.Count -gt 0) {
  Write-Kept "Website Contributor on $($Config.WebAppName)"
} else {
  Invoke-AzQuiet role assignment create --assignee-object-id $servicePrincipal.id --assignee-principal-type ServicePrincipal `
    --role $Script:Ids.WebsiteContributor --scope $web.id
  Write-Created "Website Contributor on $($Config.WebAppName)"
}

# ---- GitHub side -----------------------------------------------------------------
$secrets = [ordered]@{
  AZURE_CLIENT_ID       = $app.appId
  AZURE_TENANT_ID       = $Config.TenantId
  AZURE_SUBSCRIPTION_ID = $Config.SubscriptionId
}
Write-Host ''
Write-Host "  Repository secrets for https://github.com/$($Config.GitHubRepository)/settings/secrets/actions:"
foreach ($name in $secrets.Keys) { Write-Value $name $secrets[$name] }
Write-Host "  Environments for https://github.com/$($Config.GitHubRepository)/settings/environments: $($Config.GitHubEnvironments -join ', ')"
Write-Host '  Production is released by hand: Actions > Swap staging into production (no required reviewers needed).'

if ($SetGitHubSecrets) {
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'The GitHub CLI (gh) is not installed; set the secrets and environments by hand.' }
  & gh auth status *> $null
  if ($LASTEXITCODE -ne 0) { throw 'The GitHub CLI is not signed in; run `gh auth login` and try again.' }
  foreach ($name in $secrets.Keys) {
    & gh secret set $name --repo $Config.GitHubRepository --body $secrets[$name]
    if ($LASTEXITCODE -ne 0) { throw "gh secret set $name failed." }
    Write-Updated "secret $name"
  }
  foreach ($environment in $Config.GitHubEnvironments) {
    & gh api --method PUT "repos/$($Config.GitHubRepository)/environments/$environment" --silent
    if ($LASTEXITCODE -ne 0) { throw "gh api PUT environments/$environment failed." }
    Write-Updated "environment $environment"
  }
}
