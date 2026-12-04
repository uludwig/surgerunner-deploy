<#
.SYNOPSIS
  Step 2 of infra/MANUAL_SETUP.md: the resource group everything else goes in.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 2 'Resource group'

$exists = Invoke-Az group exists --name $Config.ResourceGroup
if ($exists) {
  $group = Invoke-Az group show --name $Config.ResourceGroup
  Write-Kept "resource group $($Config.ResourceGroup) ($($group.location))"
  if ($group.location -ne $Config.Location) {
    Write-Host "  ! The group is in $($group.location) but config.ps1 says $($Config.Location); the scripts use $($Config.Location) for new resources. Change Location to match if that is not intended." -ForegroundColor Yellow
  }
} else {
  Invoke-AzQuiet group create --name $Config.ResourceGroup --location $Config.Location
  Write-Created "resource group $($Config.ResourceGroup) in $($Config.Location)"
}
Add-SetupTag (Invoke-Az group show --name $Config.ResourceGroup).id "resource group $($Config.ResourceGroup)"
