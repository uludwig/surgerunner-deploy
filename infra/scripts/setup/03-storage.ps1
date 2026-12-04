<#
.SYNOPSIS
  Step 3 of infra/MANUAL_SETUP.md: the ADLS Gen2 storage account (the data lake) and its three containers.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 3 "Storage account $($Config.StorageAccountName) (the data lake)"

$storage = Get-ResourceInGroup 'storage account list' $Config.StorageAccountName
if (-not $storage) {
  $check = Invoke-Az storage account check-name --name $Config.StorageAccountName
  if (-not $check.nameAvailable) {
    throw "Storage account name '$($Config.StorageAccountName)' is taken elsewhere ($($check.reason)). Set StorageAccountName in config.ps1 to another 3-24 lowercase letters and digits."
  }
  $storage = Invoke-Az storage account create --name $Config.StorageAccountName --resource-group $Config.ResourceGroup --location $Config.Location `
    --kind StorageV2 --sku Standard_LRS --enable-hierarchical-namespace true --min-tls-version TLS1_2 `
    --allow-blob-public-access false --https-only true
  Write-Created "storage account $($Config.StorageAccountName) (hierarchical namespace on)"
} else {
  if (-not $storage.isHnsEnabled) {
    throw "Storage account $($Config.StorageAccountName) exists without a hierarchical namespace, which cannot be turned on afterwards. Use another name in config.ps1."
  }
  Write-Kept "storage account $($Config.StorageAccountName)"
}
Add-SetupTag $storage.id "storage account $($Config.StorageAccountName)"

# Containers through the management plane (container-rm), so Owner is enough:
# no data-plane role or account key is needed to create them.
foreach ($zone in $Script:LakeZones) {
  $exists = Invoke-Az storage container-rm exists --storage-account $Config.StorageAccountName --resource-group $Config.ResourceGroup --name $zone
  if ($exists.exists) {
    Write-Kept "container $zone"
  } else {
    Invoke-AzQuiet storage container-rm create --storage-account $Config.StorageAccountName --resource-group $Config.ResourceGroup --name $zone
    Write-Created "container $zone"
  }
}

Write-Host ''
Write-Value 'lake-dfs-url' $storage.primaryEndpoints.dfs
