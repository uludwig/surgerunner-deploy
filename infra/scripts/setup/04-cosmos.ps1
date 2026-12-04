<#
.SYNOPSIS
  Step 4 of infra/MANUAL_SETUP.md: the Cosmos DB for NoSQL serverless account, one database per slot, eight containers each.

.DESCRIPTION
  The app runs as a managed identity and data-plane RBAC cannot create containers, so they are
  created here. Partition keys match COSMOS_PARTITION_KEYS in shared/src/constants and are fixed
  once a container exists. Creating the account takes several minutes.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 4 "Cosmos DB account $($Config.CosmosAccountName)"

$cosmos = Get-ResourceInGroup 'cosmosdb list' $Config.CosmosAccountName
if (-not $cosmos) {
  $taken = Invoke-Az cosmosdb check-name-exists --name $Config.CosmosAccountName
  if ($taken) {
    throw "Cosmos DB account name '$($Config.CosmosAccountName)' is taken elsewhere. Set CosmosAccountName in config.ps1 to another name (lowercase letters, digits and hyphens)."
  }
  Write-Host '  creating the account (serverless); this takes 5 to 10 minutes...'
  $cosmos = Invoke-Az cosmosdb create --name $Config.CosmosAccountName --resource-group $Config.ResourceGroup `
    --kind GlobalDocumentDB --locations "regionName=$($Config.Location)" failoverPriority=0 isZoneRedundant=False `
    --capabilities EnableServerless --default-consistency-level Session --minimal-tls-version Tls12
  Write-Created "Cosmos DB account $($Config.CosmosAccountName)"
} else {
  Write-Kept "Cosmos DB account $($Config.CosmosAccountName)"
}
Add-SetupTag $cosmos.id "Cosmos DB account $($Config.CosmosAccountName)"

foreach ($database in $Config.CosmosDatabases) {
  $exists = Invoke-Az cosmosdb sql database exists --resource-group $Config.ResourceGroup --account-name $Config.CosmosAccountName --name $database
  if ($exists) {
    Write-Kept "database $database"
  } else {
    Invoke-AzQuiet cosmosdb sql database create --resource-group $Config.ResourceGroup --account-name $Config.CosmosAccountName --name $database
    Write-Created "database $database"
  }
  foreach ($container in $Script:CosmosContainers.Keys) {
    $partitionKey = $Script:CosmosContainers[$container]
    $exists = Invoke-Az cosmosdb sql container exists --resource-group $Config.ResourceGroup --account-name $Config.CosmosAccountName --database-name $database --name $container
    if ($exists) {
      Write-Kept "  container $database/$container"
    } else {
      Invoke-AzQuiet cosmosdb sql container create --resource-group $Config.ResourceGroup --account-name $Config.CosmosAccountName `
        --database-name $database --name $container --partition-key-path $partitionKey
      Write-Created "  container $database/$container ($partitionKey)"
    }
  }
}

Write-Host ''
Write-Value 'cosmos-account' $cosmos.name
Write-Value 'cosmos-endpoint' $cosmos.documentEndpoint
