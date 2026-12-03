<#
.SYNOPSIS
  Runs the SurgeRunner setup steps of infra/MANUAL_SETUP.md in order (1 to 10), then prints the worksheet and what is left.

.DESCRIPTION
  Each step is its own script (01-entra.ps1 ... 10-github-deploy-identity.ps1) and can be run on
  its own. Every step looks up what exists before it creates anything, so this is safe to run
  again after a failure, after editing config.ps1, or over resources created by hand.

.PARAMETER Steps
  Which steps to run, e.g. -Steps 3,4,5. Default: all ten.

.PARAMETER SetGitHubSecrets
  Also set the GitHub repository secrets and create the environments with the GitHub CLI (step 10).

.EXAMPLE
  ./setup.ps1
.EXAMPLE
  ./setup.ps1 -Steps 6,7,8
#>
#Requires -Version 7.2
param(
  [int[]] $Steps = (1..10),
  [switch] $SetGitHubSecrets
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scripts = Get-ChildItem -Path $PSScriptRoot -Filter '*.ps1' | Where-Object { $_.Name -match '^\d\d-' } | Sort-Object Name
foreach ($number in ($Steps | Sort-Object -Unique)) {
  $script = $scripts | Where-Object { [int] $_.Name.Substring(0, 2) -eq $number } | Select-Object -First 1
  if (-not $script) { throw "There is no script for step $number (steps 11 and 12 are by hand; see infra/MANUAL_SETUP.md)." }
  if ($number -eq 10) {
    & $script.FullName -SetGitHubSecrets:$SetGitHubSecrets
  } else {
    & $script.FullName
  }
}

. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Host ''
Write-Host '== Worksheet (infra/MANUAL_SETUP.md)' -ForegroundColor Cyan
Show-Worksheet (Get-Worksheet)
Write-Host ''
Write-Host '== Left to do by hand' -ForegroundColor Cyan
if (-not $SetGitHubSecrets) {
  Write-Host '  step 10: the three repository secrets and the dev, staging and production environments in GitHub (values above), or re-run with -SetGitHubSecrets'
}
Write-Host '  step 11: GitHub > Actions > Deploy dev slot > Run workflow, then sign in to https://<dev-host> and open Admin > Health; release with Actions > Swap staging into production'
Write-Host '  step 12: first sign-in as a member of the admin group, first run'
