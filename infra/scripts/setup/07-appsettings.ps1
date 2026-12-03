<#
.SYNOPSIS
  Step 7 of infra/MANUAL_SETUP.md: the App Service settings on the site and on each slot.

.DESCRIPTION
  Applies infra/appsettings/production.json, staging.json and dev.json (the same files the
  guide pastes into Advanced edit), with the worksheet placeholders filled from the resources
  steps 1 to 5 created (the Application Insights and log shipping settings only when step 5 ran), DUCKDB_MEMORY_LIMIT sized from the plan (1GB on P0v3, 2GB above) and
  JOB_TIMEZONE and PRINCIPAL_ACCESS_RESOLVE_APPS (ResolveAppPrincipals) from config.ps1. The four slot settings are marked sticky so they never move on swap.
  A slot that signs in as an app registration (MANUAL_SETUP.md 9a) keeps its GRAPH_AUTH_TYPE.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 7 'App settings'

$sheet = Get-Worksheet
$placeholders = [ordered]@{
  'tenant-id'       = $sheet.TenantId
  'client-id'       = $sheet.ClientId
  'admin-group-id'  = $sheet.AdminGroupId
  'cosmos-endpoint' = $sheet.CosmosEndpoint
  'lake-dfs-url'    = $sheet.LakeDfsUrl
}
$missing = @($placeholders.Keys | Where-Object { -not $placeholders[$_] })
if ($missing.Count -gt 0) {
  throw "Cannot fill <$($missing -join '>, <')>. Run the earlier steps first (1 for Entra, 3 storage, 4 Cosmos)."
}
# Application Insights is optional: without the component (step 5) the two agent
# settings are left out, and the server runs the same. Re-run this step after step 5 to add them.
$appInsightsSettings = @('APPLICATIONINSIGHTS_CONNECTION_STRING', 'ApplicationInsightsAgent_EXTENSION_VERSION')
if ($sheet.AppInsightsConnectionString) {
  $placeholders['appinsights-connection-string'] = $sheet.AppInsightsConnectionString
} else {
  Write-Host "  ! Application Insights '$($Config.AppInsightsName)' not found; leaving out $($appInsightsSettings -join ' and ')." -ForegroundColor Yellow
}
# Log shipping is optional too: without the endpoint and rule (step 5) the four
# AZURE_MONITOR_* settings are left out and the server logs to App Service only.
$logShippingSettings = @('AZURE_MONITOR_LOGGING_ENABLED', 'AZURE_MONITOR_DCE_ENDPOINT', 'AZURE_MONITOR_DCR_RULE_ID', 'AZURE_MONITOR_STREAM_NAME')
$logShipping = [bool] ($sheet.DceEndpoint -and $sheet.DcrImmutableId)
if ($logShipping) {
  $placeholders['dce-logs-ingestion-url'] = $sheet.DceEndpoint
  $placeholders['dcr-immutable-id'] = $sheet.DcrImmutableId
} else {
  Write-Host "  ! Data collection rule '$($Config.DcrName)' not found; leaving out the AZURE_MONITOR_* settings." -ForegroundColor Yellow
}

$plan = Invoke-Az appservice plan show --resource-group $Config.ResourceGroup --name $Config.PlanName
$duckdbMemory = if ($plan.sku.name -eq 'P0v3') { '1GB' } else { '2GB' }
$settingsDir = Join-Path $PSScriptRoot '..' '..' 'appsettings'

foreach ($slot in (Get-SiteSlots)) {
  $slotArgs = Get-SlotArguments $slot
  $label = Get-SiteLabel $slot
  $fileName = if ($slot) { "$slot.json" } else { 'production.json' }
  $settings = Get-Content (Join-Path $settingsDir $fileName) -Raw | ConvertFrom-Json -NoEnumerate
  if (-not $sheet.AppInsightsConnectionString) {
    $settings = @($settings | Where-Object { $appInsightsSettings -notcontains $_.name })
  }
  if (-not $logShipping) {
    $settings = @($settings | Where-Object { $logShippingSettings -notcontains $_.name })
  }
  # A slot switched to an app registration (MANUAL_SETUP.md 9a, graph-app-registration.ps1)
  # keeps that choice: the files say managedSystemIdentity, which would switch it back.
  $listArgs = @('webapp', 'config', 'appsettings', 'list', '--resource-group', $Config.ResourceGroup, '--name', $Config.WebAppName) + $slotArgs
  $current = Invoke-AzList @listArgs
  $currentAuthType = @($current | Where-Object { $_.name -eq 'GRAPH_AUTH_TYPE' } | ForEach-Object { [string] $_.value }) | Select-Object -First 1
  if ($currentAuthType -and $currentAuthType -ne 'managedSystemIdentity') {
    $settings = @($settings | Where-Object { $_.name -ne 'GRAPH_AUTH_TYPE' })
    Write-Kept "$label`: GRAPH_AUTH_TYPE=$currentAuthType"
  }
  foreach ($setting in $settings) {
    foreach ($key in $placeholders.Keys) { $setting.value = $setting.value.Replace("<$key>", [string] $placeholders[$key]) }
    if ($setting.name -eq 'DUCKDB_MEMORY_LIMIT') { $setting.value = $duckdbMemory }
    if ($setting.name -eq 'JOB_TIMEZONE') { $setting.value = $Config.JobTimezone }
    if ($setting.name -eq 'PRINCIPAL_ACCESS_RESOLVE_APPS') { $setting.value = if (Test-AppPrincipalLookup) { 'true' } else { 'false' } }
  }
  $file = ConvertTo-JsonFile $settings
  try {
    Invoke-AzQuiet webapp config appsettings set --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs --settings "@$file"
  } finally {
    Remove-Item $file -ErrorAction SilentlyContinue
  }
  # The four slot settings stay with the slot on swap.
  $sticky = @($settings | Where-Object { $_.slotSetting } | ForEach-Object { "$($_.name)=$($_.value)" })
  Invoke-AzQuiet webapp config appsettings set --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs --slot-settings @sticky
  Write-Updated "$label`: $($settings.Count) settings from $fileName; sticky $($sticky -join ', ')"
}

Write-Host ''
Write-Host "  DUCKDB_MEMORY_LIMIT is $duckdbMemory for plan $($plan.sku.name); JOB_TIMEZONE is $($Config.JobTimezone)."
Write-Host "  PRINCIPAL_ACCESS_RESOLVE_APPS is $(if (Test-AppPrincipalLookup) { 'true (run step 9 for Application.Read.All)' } else { 'false' })."
Write-Host '  /server/bootstrap on each site reports the slot settings once the app is deployed.'
