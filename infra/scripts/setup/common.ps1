# Shared helpers for the SurgeRunner setup scripts. Dot-sourced by every
# NN-*.ps1; not meant to be run on its own.
#
# Everything goes through the Azure CLI (`az`), which works the same in Azure
# Cloud Shell (PowerShell, or `pwsh` from bash) and on a workstation that has
# run `az login`. Checks use list commands, which return empty rather than
# failing, so a missing resource is a value, not an error.

#Requires -Version 7.2
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'config.ps1')

# Quiet warnings and let az install the extensions it needs (application-insights)
# for this session only; nothing is written to the user's az configuration.
$env:AZURE_CORE_ONLY_SHOW_ERRORS = 'true'
$env:AZURE_EXTENSION_USE_DYNAMIC_INSTALL = 'yes_without_prompt'

# Well-known ids, the same in every tenant.
$Script:Ids = @{
  MicrosoftGraphAppId        = '00000003-0000-0000-c000-000000000000'
  SharePointOnlineAppId      = '00000003-0000-0ff1-ce00-000000000000'   # Office 365 SharePoint Online
  GraphUserReadDelegated     = 'e1fe6dd8-ba31-4d61-89e7-88639da4683d'   # User.Read (Scope)
  StorageBlobDataContributor = 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'
  WebsiteContributor         = 'de139f84-1756-47ae-9be6-808fbbe84772'
  CosmosDataContributor      = '00000000-0000-0000-0000-000000000002'   # data-plane built-in role
  MonitoringMetricsPublisher = '3913510d-42f4-4e42-8a64-420c390055eb'
  GitHubIssuer               = 'https://token.actions.githubusercontent.com'
  GitHubAudience             = 'api://AzureADTokenExchange'
}

# Microsoft Graph application roles the server's managed identity needs (step 9).
# Resolved by value against the Graph service principal; ids kept as a fallback.
$Script:GraphAppRoles = @(
  @{ Value = 'User.Read.All';        Id = 'df021288-bdef-4463-88db-98f22de89214' }
  @{ Value = 'GroupMember.Read.All'; Id = '98830695-27a2-44f7-8c18-0c3ebc9698f6' }
  @{ Value = 'Files.Read.All';       Id = '01d4889c-1287-42c6-ac1f-5d1e02578ef6' }
  @{ Value = 'Sites.Read.All';       Id = '332a536c-c7ef-4017-ab91-336970924f0d' }
  @{ Value = 'Reports.Read.All';     Id = '230c1aed-a721-4c5d-9cb4-a90514e508ef' }
)

# SharePoint (not Graph) application roles the server's managed identity needs (step 9), for the
# SharePoint REST calls Graph cannot make: site-admin writes site collection administrators;
# site inventory, principal access and the OneDrive report (sharing link dates) read with it.
# Resolved by value against the Office 365 SharePoint Online service principal.
$Script:SharePointAppRoles = @('Sites.FullControl.All')

# Optional Graph role, granted by step 9 only with $Config.ResolveAppPrincipals: lets the
# principal-access module look apps up by id (PRINCIPAL_ACCESS_RESOLVE_APPS, set by step 7).
$Script:AppLookupGraphRole = @{ Value = 'Application.Read.All'; Id = '9a5d68dd-52b0-4cc2-bd40-abcf44ac3a30' }

# True when config.ps1 switches the optional app lookup on (older config files lack the key).
function Test-AppPrincipalLookup { return [bool] ($Config.Contains('ResolveAppPrincipals') -and $Config.ResolveAppPrincipals) }

$Script:Slots = @('dev', 'staging')                 # production is the site itself
$Script:LakeZones = @('raw', 'curated', 'latest')
# Must match COSMOS_PARTITION_KEYS in shared/src/constants; partition keys are fixed once created.
$Script:CosmosContainers = [ordered]@{
  settings = '/id'; runs = '/module'; units = '/runId'; drives = '/id'
  plans = '/runId'; auditlog = '/runId'; jobs = '/id'; targets = '/module'
}
$Script:StickySettings = @('APP_ROLE', 'JOBS_ENABLED', 'AZURE_COSMOS_DB', 'LAKE_PREFIX')

function Write-Step([int] $Number, [string] $Title) {
  Write-Host ''
  Write-Host "== Step $Number. $Title" -ForegroundColor Cyan
}
function Write-Created([string] $What) { Write-Host "  + created $What" -ForegroundColor Green }
function Write-Kept([string] $What)    { Write-Host "  = $What already in place" -ForegroundColor DarkGray }
function Write-Updated([string] $What) { Write-Host "  ~ updated $What" -ForegroundColor Yellow }
function Write-Value([string] $Name, [string] $Value) { Write-Host ("  {0,-30} {1}" -f $Name, $Value) }

# Run az with JSON output and return the parsed result. Throws when az fails.
# Returns $null when az printed nothing.
function Invoke-Az {
  param([Parameter(ValueFromRemainingArguments = $true)] [string[]] $Arguments)
  $output = & az @Arguments --output json
  if ($LASTEXITCODE -ne 0) { throw "az $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
  if (-not $output) { return $null }
  return ($output -join "`n") | ConvertFrom-Json -NoEnumerate -Depth 64
}

# Like Invoke-Az for commands that return a list: always an array, possibly empty.
function Invoke-AzList {
  param([Parameter(ValueFromRemainingArguments = $true)] [string[]] $Arguments)
  $result = Invoke-Az @Arguments
  if ($null -eq $result) { return , @() }
  return , @($result)
}

# Run az for its side effect only; output is discarded, failure throws.
function Invoke-AzQuiet {
  param([Parameter(ValueFromRemainingArguments = $true)] [string[]] $Arguments)
  & az @Arguments --output none
  if ($LASTEXITCODE -ne 0) { throw "az $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
}

# Write an object as JSON to a temp file and return the path, for az's @file
# arguments. Avoids shell quoting differences between hosts.
function ConvertTo-JsonFile([object] $Object) {
  $path = Join-Path ([System.IO.Path]::GetTempPath()) ('surgerunner-' + [guid]::NewGuid().ToString('n') + '.json')
  ConvertTo-Json -InputObject $Object -Depth 32 -Compress | Set-Content -Path $path -Encoding utf8 -NoNewline
  return $path
}

# Microsoft Graph calls through az rest (the signed-in user's Graph token).
function Invoke-Graph([string] $Method, [string] $Path, [object] $Body = $null) {
  $url = "https://graph.microsoft.com/v1.0$Path"
  if ($null -eq $Body) { return Invoke-Az rest --method $Method --url $url }
  $file = ConvertTo-JsonFile $Body
  try {
    return Invoke-Az rest --method $Method --url $url --headers 'Content-Type=application/json' --body "@$file"
  } finally { Remove-Item $file -ErrorAction SilentlyContinue }
}

# Eight lowercase hex characters derived from the subscription and resource
# group: the same suffix on every run, different per deployment.
function Get-NameSuffix {
  $bytes = [System.Text.Encoding]::UTF8.GetBytes("$($Config.SubscriptionId)/$($Config.ResourceGroup)".ToLowerInvariant())
  $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
  return (($hash[0..3] | ForEach-Object { $_.ToString('x2') }) -join '')
}

# Sign-in check, subscription selection and the derived names. Called once per script.
function Initialize-Setup {
  $account = $null
  try { $account = Invoke-Az account show } catch { $account = $null }
  if (-not $account) { throw 'Not signed in. Run `az login` (not needed in Cloud Shell) and try again.' }
  if ($Config.SubscriptionId -and $account.id -ne $Config.SubscriptionId) {
    Invoke-AzQuiet account set --subscription $Config.SubscriptionId
    $account = Invoke-Az account show
  }
  $Config.SubscriptionId = $account.id
  $Config.TenantId = $account.tenantId
  if (-not $Config.WebAppName) { $Config.WebAppName = 'surgerunner-' + (Get-NameSuffix) }
  if (-not $Config.StorageAccountName) { $Config.StorageAccountName = 'surgerunnerlake' + (Get-NameSuffix) }
  if (-not $Config.CosmosAccountName) { $Config.CosmosAccountName = 'surgerunner-cosmos-' + (Get-NameSuffix) }
  $Config.CosmosDatabases = @('surgerunner-prod', 'surgerunner-staging', 'surgerunner-dev')
  Write-Host "Subscription $($account.name) ($($account.id)), tenant $($account.tenantId), resource group $($Config.ResourceGroup) in $($Config.Location)" -ForegroundColor DarkGray
}

# ---- Lookups shared by several steps (each returns $null when missing) ----

function Get-SignInApp {
  $apps = Invoke-AzList ad app list --display-name $Config.SignInAppName --query "[?displayName=='$($Config.SignInAppName)']"
  if ($apps.Count -gt 1) { throw "More than one app registration is named '$($Config.SignInAppName)'. Rename or delete the extra one." }
  if ($apps.Count -eq 1) { return $apps[0] }
  return $null
}

function Get-AdminGroup {
  $groups = Invoke-AzList ad group list --display-name $Config.AdminGroupName --query "[?displayName=='$($Config.AdminGroupName)']"
  if ($groups.Count -gt 1) { throw "More than one group is named '$($Config.AdminGroupName)'." }
  if ($groups.Count -eq 1) { return $groups[0] }
  return $null
}

# $ListCommand is the az command that lists the type, e.g. 'storage account list'.
function Get-ResourceInGroup([string] $ListCommand, [string] $Name) {
  $azArgs = @($ListCommand.Split(' ')) + @('--resource-group', $Config.ResourceGroup, '--query', "[?name=='$Name']")
  $items = Invoke-AzList @azArgs
  if ($items.Count -eq 1) { return $items[0] }
  return $null
}

# Tags from config.ps1 on one resource (or the group), added to the tags it has: tags set by
# others are kept. Does nothing when config.ps1 has no Tags.
function Add-SetupTag([string] $ResourceId, [string] $Label) {
  if (-not $Config.Contains('Tags') -or $Config.Tags.Count -eq 0) { return }
  $pairs = @(foreach ($name in $Config.Tags.Keys) { "$name=$($Config.Tags[$name])" })
  Invoke-AzQuiet tag update --resource-id $ResourceId --operation Merge --tags @pairs
  Write-Updated "tags on $Label ($($Config.Tags.Count))"
}

# The site and its slots: '' for production, then each slot name.
function Get-SiteSlots { return @('') + $Script:Slots }

function Get-SlotArguments([string] $Slot) {
  if ($Slot) { return , @('--slot', $Slot) }
  return , @()
}

function Get-SiteLabel([string] $Slot) {
  if ($Slot) { return "$($Config.WebAppName)/$Slot" }
  return $Config.WebAppName
}

function Get-SiteIdentity([string] $Slot) {
  $azArgs = @('webapp', 'identity', 'show', '--resource-group', $Config.ResourceGroup, '--name', $Config.WebAppName) + (Get-SlotArguments $Slot)
  try { $identity = Invoke-Az @azArgs } catch { return $null }
  if ($identity -and $identity.principalId) { return $identity.principalId }
  return $null
}

function Get-SiteHost([string] $Slot) {
  $azArgs = @('webapp', 'show', '--resource-group', $Config.ResourceGroup, '--name', $Config.WebAppName, '--query', 'defaultHostName') + (Get-SlotArguments $Slot)
  try { return Invoke-Az @azArgs } catch { return $null }
}

# The server's log table and stream (src/utils/azuremonitortransport.ts writes these columns).
$Script:LogTable = 'SurgeRunnerLogs_CL'
$Script:LogStream = "Custom-$($Script:LogTable)"
$Script:LogColumns = [ordered]@{
  TimeGenerated = 'datetime'; Level = 'string'; Message = 'string'; Source = 'string'
  Service = 'string'; Instance = 'string'; Environment = 'string'; Properties = 'string'
}

function Get-DcrUrl {
  return "https://management.azure.com/subscriptions/$($Config.SubscriptionId)/resourceGroups/$($Config.ResourceGroup)" +
    "/providers/Microsoft.Insights/dataCollectionRules/$($Config.DcrName)?api-version=2023-03-11"
}

# The data collection rule, or $null when step 5 has not created it.
function Get-LogsDcr {
  $rules = Invoke-AzList resource list --resource-group $Config.ResourceGroup --resource-type Microsoft.Insights/dataCollectionRules --query "[?name=='$($Config.DcrName)']"
  if ($rules.Count -ne 1) { return $null }
  return Invoke-Az rest --method get --url (Get-DcrUrl)
}

# Everything the worksheet in infra/MANUAL_SETUP.md asks for, looked up live.
# Missing values are $null; callers decide whether that is an error.
function Get-Worksheet {
  $sheet = [ordered]@{ TenantId = $Config.TenantId; SubscriptionId = $Config.SubscriptionId }
  $app = Get-SignInApp
  $sheet.ClientId = if ($app) { $app.appId } else { $null }
  $group = Get-AdminGroup
  $sheet.AdminGroupId = if ($group) { $group.id } else { $null }
  $storage = Get-ResourceInGroup 'storage account list' $Config.StorageAccountName
  $sheet.LakeDfsUrl = if ($storage) { $storage.primaryEndpoints.dfs } else { $null }
  $cosmos = Get-ResourceInGroup 'cosmosdb list' $Config.CosmosAccountName
  $sheet.CosmosAccount = if ($cosmos) { $cosmos.name } else { $null }
  $sheet.CosmosEndpoint = if ($cosmos) { $cosmos.documentEndpoint } else { $null }
  $ai = Get-ResourceInGroup 'resource list --resource-type Microsoft.Insights/components' $Config.AppInsightsName
  $sheet.AppInsightsConnectionString = $null
  if ($ai) {
    $component = Invoke-Az monitor app-insights component show --app $Config.AppInsightsName --resource-group $Config.ResourceGroup
    $sheet.AppInsightsConnectionString = $component.connectionString
  }
  $dce = Get-ResourceInGroup 'monitor data-collection endpoint list' $Config.DceName
  $sheet.DceEndpoint = if ($dce) { $dce.logsIngestion.endpoint } else { $null }
  $dcr = Get-LogsDcr
  $sheet.DcrImmutableId = if ($dcr) { $dcr.properties.immutableId } else { $null }
  foreach ($slot in (Get-SiteSlots)) {
    $label = if ($slot) { $slot } else { 'prod' }
    $sheet["$($label)Host"] = Get-SiteHost $slot
    $sheet["$($label)PrincipalId"] = Get-SiteIdentity $slot
  }
  $deployApps = Invoke-AzList ad app list --display-name $Config.DeployAppName --query "[?displayName=='$($Config.DeployAppName)']"
  $sheet.DeployClientId = if ($deployApps.Count -ge 1) { $deployApps[0].appId } else { $null }
  return $sheet
}

function Show-Worksheet([System.Collections.IDictionary] $Sheet) {
  foreach ($key in $Sheet.Keys) {
    $value = if ($null -eq $Sheet[$key]) { '(not yet)' } else { [string] $Sheet[$key] }
    Write-Value $key $value
  }
}
