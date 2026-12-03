<#
.SYNOPSIS
  Step 9 of infra/MANUAL_SETUP.md: Microsoft Graph application roles for the three site identities.

.DESCRIPTION
  Managed identities cannot be given Graph permissions in the portal. This assigns
  User.Read.All, GroupMember.Read.All, Files.Read.All, Sites.Read.All and Reports.Read.All
  (all read-only) to the production site and both slots through Microsoft Graph (az rest).

  With ResolveAppPrincipals = $true in config.ps1 it also grants Graph Application.Read.All
  (read-only), which the principal-access module uses to look apps up by id.

  It also grants the SharePoint application permission Sites.FullControl.All (Office 365
  SharePoint Online), for the SharePoint REST calls Graph cannot make: the site-admin module
  adds and removes site collection administrators; the site inventory and principal-access
  modules read site administrators, SharePoint groups and permissions; the OneDrive report
  reads when each sharing link was created.

  Needs: Global Administrator or Privileged Role Administrator. The same grant is available as
  ../grant-graph-app-roles.ps1 for the Microsoft.Graph PowerShell module.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 9 'Microsoft Graph and SharePoint application permissions'

$graphServicePrincipal = Invoke-Az ad sp show --id $Script:Ids.MicrosoftGraphAppId
$graphRoles = @($Script:GraphAppRoles)
if (Test-AppPrincipalLookup) { $graphRoles += $Script:AppLookupGraphRole }

foreach ($slot in (Get-SiteSlots)) {
  $label = Get-SiteLabel $slot
  $principalId = Get-SiteIdentity $slot
  if (-not $principalId) { throw "$label has no system-assigned identity; run 06-appservice.ps1 first." }
  $assigned = @((Invoke-Graph GET "/servicePrincipals/$principalId/appRoleAssignments").value)

  foreach ($role in $graphRoles) {
    $appRole = $graphServicePrincipal.appRoles | Where-Object { $_.value -eq $role.Value -and $_.allowedMemberTypes -contains 'Application' } | Select-Object -First 1
    $roleId = if ($appRole) { $appRole.id } else { $role.Id }
    if (@($assigned | Where-Object { $_.appRoleId -eq $roleId }).Count -gt 0) {
      Write-Kept "$label`: $($role.Value)"
    } else {
      Invoke-Graph POST "/servicePrincipals/$principalId/appRoleAssignments" @{
        principalId = $principalId; resourceId = $graphServicePrincipal.id; appRoleId = $roleId
      } | Out-Null
      Write-Created "$label`: $($role.Value)"
    }
  }
}

Write-Host ''
Write-Host '  SharePoint application permissions (SharePoint REST: site admin, site inventory, principal access, OneDrive link dates)'
$sharePointServicePrincipal = Invoke-Az ad sp show --id $Script:Ids.SharePointOnlineAppId
foreach ($slot in (Get-SiteSlots)) {
  $label = Get-SiteLabel $slot
  $principalId = Get-SiteIdentity $slot
  $assigned = @((Invoke-Graph GET "/servicePrincipals/$principalId/appRoleAssignments").value)
  foreach ($value in $Script:SharePointAppRoles) {
    $appRole = $sharePointServicePrincipal.appRoles | Where-Object { $_.value -eq $value -and $_.allowedMemberTypes -contains 'Application' } | Select-Object -First 1
    if (-not $appRole) { throw "SharePoint application role $value not found on Office 365 SharePoint Online" }
    if (@($assigned | Where-Object { $_.appRoleId -eq $appRole.id -and $_.resourceId -eq $sharePointServicePrincipal.id }).Count -gt 0) {
      Write-Kept "$label`: SharePoint $value"
    } else {
      Invoke-Graph POST "/servicePrincipals/$principalId/appRoleAssignments" @{
        principalId = $principalId; resourceId = $sharePointServicePrincipal.id; appRoleId = $appRole.id
      } | Out-Null
      Write-Created "$label`: SharePoint $value"
    }
  }
}

Write-Host ''
Write-Host '  Graph role assignments can take a few minutes to take effect.'
