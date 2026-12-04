<#
.SYNOPSIS
  Step 5 of infra/MANUAL_SETUP.md: the Log Analytics workspace, the workspace-based Application Insights component,
  and the custom table, data collection endpoint and rule the server ships its own log lines through.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 5 'Log Analytics and Application Insights'

$workspace = Get-ResourceInGroup 'monitor log-analytics workspace list' $Config.LogAnalyticsName
if (-not $workspace) {
  $workspace = Invoke-Az monitor log-analytics workspace create --resource-group $Config.ResourceGroup --workspace-name $Config.LogAnalyticsName `
    --location $Config.Location --retention-time 30
  Write-Created "Log Analytics workspace $($Config.LogAnalyticsName) (30-day retention)"
} else {
  Write-Kept "Log Analytics workspace $($Config.LogAnalyticsName)"
}

$component = Get-ResourceInGroup 'resource list --resource-type Microsoft.Insights/components' $Config.AppInsightsName
if (-not $component) {
  Invoke-AzQuiet monitor app-insights component create --app $Config.AppInsightsName --resource-group $Config.ResourceGroup `
    --location $Config.Location --kind web --application-type web --workspace $workspace.id
  Write-Created "Application Insights $($Config.AppInsightsName) (workspace-based)"
} else {
  Write-Kept "Application Insights $($Config.AppInsightsName)"
}
$component = Invoke-Az monitor app-insights component show --app $Config.AppInsightsName --resource-group $Config.ResourceGroup
Add-SetupTag $workspace.id "Log Analytics workspace $($Config.LogAnalyticsName)"
Add-SetupTag $component.id "Application Insights $($Config.AppInsightsName)"

# The server's own log lines go through the Logs Ingestion API
# (src/utils/azuremonitortransport.ts): custom table <- DCR <- DCE.
$tables = Invoke-AzList monitor log-analytics workspace table list --resource-group $Config.ResourceGroup `
  --workspace-name $Config.LogAnalyticsName --query "[?name=='$($Script:LogTable)']"
$columns = @($Script:LogColumns.Keys | ForEach-Object { "$_=$($Script:LogColumns[$_])" })
if ($tables.Count -eq 0) {
  Invoke-AzQuiet monitor log-analytics workspace table create --resource-group $Config.ResourceGroup `
    --workspace-name $Config.LogAnalyticsName --name $Script:LogTable --retention-time 30 --columns @columns
  Write-Created "table $($Script:LogTable) in $($Config.LogAnalyticsName)"
} else {
  # Brings the columns in line (adds any the transport gained since the table was made).
  Invoke-AzQuiet monitor log-analytics workspace table update --resource-group $Config.ResourceGroup `
    --workspace-name $Config.LogAnalyticsName --name $Script:LogTable --columns @columns
  Write-Updated "table $($Script:LogTable) columns"
}

$dce = Get-ResourceInGroup 'monitor data-collection endpoint list' $Config.DceName
if (-not $dce) {
  $dce = Invoke-Az monitor data-collection endpoint create --resource-group $Config.ResourceGroup --name $Config.DceName `
    --location $Config.Location --public-network-access Enabled
  Write-Created "data collection endpoint $($Config.DceName)"
} else {
  Write-Kept "data collection endpoint $($Config.DceName)"
}
Add-SetupTag $dce.id "data collection endpoint $($Config.DceName)"

# PUT is idempotent: the rule is brought in line with this definition on every run.
$rule = @{
  location   = $Config.Location
  properties = @{
    dataCollectionEndpointId = $dce.id
    streamDeclarations       = @{
      $Script:LogStream = @{ columns = @($Script:LogColumns.Keys | ForEach-Object { @{ name = $_; type = $Script:LogColumns[$_] } }) }
    }
    destinations             = @{ logAnalytics = @(@{ workspaceResourceId = $workspace.id; name = 'law' }) }
    dataFlows                = @(@{ streams = @($Script:LogStream); destinations = @('law'); transformKql = 'source'; outputStream = $Script:LogStream })
  }
}
$file = ConvertTo-JsonFile $rule
try {
  Invoke-AzQuiet rest --method put --url (Get-DcrUrl) --headers 'Content-Type=application/json' --body "@$file"
} finally { Remove-Item $file -ErrorAction SilentlyContinue }
Write-Updated "data collection rule $($Config.DcrName) ($($Script:LogStream) -> $($Script:LogTable))"
$dcr = Get-LogsDcr
Add-SetupTag $dcr.id "data collection rule $($Config.DcrName)"

Write-Host ''
Write-Value 'appinsights-connection-string' $component.connectionString
Write-Value 'dce-logs-ingestion-url' $dce.logsIngestion.endpoint
Write-Value 'dcr-immutable-id' $dcr.properties.immutableId
Write-Host '  Step 8 grants Monitoring Metrics Publisher on the rule; step 7 writes the four AZURE_MONITOR_* settings.'
