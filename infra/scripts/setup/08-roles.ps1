<#
.SYNOPSIS
  Step 8 of infra/MANUAL_SETUP.md: Storage Blob Data Contributor, Cosmos DB Built-in Data Contributor and (when step 5 ran)
  Monitoring Metrics Publisher on the log data collection rule for the three site identities.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 8 'Role assignments for the three identities'

$storage = Get-ResourceInGroup 'storage account list' $Config.StorageAccountName
if (-not $storage) { throw "Storage account $($Config.StorageAccountName) not found; run 03-storage.ps1 first." }
$cosmos = Get-ResourceInGroup 'cosmosdb list' $Config.CosmosAccountName
if (-not $cosmos) { throw "Cosmos DB account $($Config.CosmosAccountName) not found; run 04-cosmos.ps1 first." }
$dcr = Get-LogsDcr
if (-not $dcr) { Write-Host "  ! Data collection rule '$($Config.DcrName)' not found; skipping Monitoring Metrics Publisher (run 05-monitoring.ps1 to ship logs)." -ForegroundColor Yellow }
$cosmosAssignments = Invoke-AzList cosmosdb sql role assignment list --resource-group $Config.ResourceGroup --account-name $Config.CosmosAccountName

foreach ($slot in (Get-SiteSlots)) {
  $label = Get-SiteLabel $slot
  $principalId = Get-SiteIdentity $slot
  if (-not $principalId) { throw "$label has no system-assigned identity; run 06-appservice.ps1 first." }

  $existing = Invoke-AzList role assignment list --assignee $principalId --scope $storage.id --role $Script:Ids.StorageBlobDataContributor
  if ($existing.Count -gt 0) {
    Write-Kept "$label`: Storage Blob Data Contributor on $($storage.name)"
  } else {
    Invoke-AzQuiet role assignment create --assignee-object-id $principalId --assignee-principal-type ServicePrincipal `
      --role $Script:Ids.StorageBlobDataContributor --scope $storage.id
    Write-Created "$label`: Storage Blob Data Contributor on $($storage.name)"
  }

  $hasCosmos = @($cosmosAssignments | Where-Object { $_.principalId -eq $principalId -and $_.roleDefinitionId -like "*/$($Script:Ids.CosmosDataContributor)" })
  if ($hasCosmos.Count -gt 0) {
    Write-Kept "$label`: Cosmos DB Built-in Data Contributor on $($cosmos.name)"
  } else {
    Invoke-AzQuiet cosmosdb sql role assignment create --resource-group $Config.ResourceGroup --account-name $Config.CosmosAccountName `
      --scope '/' --principal-id $principalId --role-definition-id $Script:Ids.CosmosDataContributor
    Write-Created "$label`: Cosmos DB Built-in Data Contributor on $($cosmos.name)"
  }

  if ($dcr) {
    $existing = Invoke-AzList role assignment list --assignee $principalId --scope $dcr.id --role $Script:Ids.MonitoringMetricsPublisher
    if ($existing.Count -gt 0) {
      Write-Kept "$label`: Monitoring Metrics Publisher on $($dcr.name)"
    } else {
      Invoke-AzQuiet role assignment create --assignee-object-id $principalId --assignee-principal-type ServicePrincipal `
        --role $Script:Ids.MonitoringMetricsPublisher --scope $dcr.id
      Write-Created "$label`: Monitoring Metrics Publisher on $($dcr.name)"
    }
  }
}

Write-Host ''
Write-Host '  Role assignments take a minute or two to propagate; Admin > Health reports cosmos and lake as degraded until they do. Log shipping can take up to 30 minutes (403 in the log stream until then).'
