<#
.SYNOPSIS
  Grant Microsoft Graph application roles to the App Service system identities.

.DESCRIPTION
  SurgeRunner's server runs as the App Service managed identity (GRAPH_AUTH_TYPE=managedSystemIdentity).
  Managed identities cannot receive Graph permissions through the portal; an admin assigns the app
  roles with this script once per identity (production site and each slot).

  Roles for Phase 1 (read-only OneDrive crawl and the auth middleware's group lookups):
    User.Read.All          list users, resolve UPNs
    GroupMember.Read.All   admin group membership (transitiveMemberOf)
    Files.Read.All         drive items and permissions
    Sites.Read.All         document libraries (Phase 2 modules)
    Reports.Read.All       usage reports (Phase 2)

  It also grants the SharePoint (Office 365 SharePoint Online) application role
  Sites.FullControl.All, for the SharePoint REST calls Graph cannot make: the site-admin module
  adds or removes site collection administrators; site inventory, principal access and the
  OneDrive report (sharing link dates) read with it. Pass -SkipSharePoint to leave it out.

  Optional: -IncludeAppLookup also grants Graph Application.Read.All (read-only), so the
  principal-access module can look apps up by id. Set PRINCIPAL_ACCESS_RESOLVE_APPS=true on the
  slot as well.

.PARAMETER PrincipalIds
  Object ids of the managed identities (Identity blade of the web app and of each slot).

.EXAMPLE
  ./grant-graph-app-roles.ps1 -PrincipalIds @('<prod-principal-id>', '<dev-principal-id>', '<staging-principal-id>')

  Requires: Microsoft.Graph PowerShell module; a Global Administrator or Privileged Role Administrator.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)] [string[]] $PrincipalIds,
  [string[]] $Roles = @('User.Read.All', 'GroupMember.Read.All', 'Files.Read.All', 'Sites.Read.All', 'Reports.Read.All'),
  [switch] $SkipSharePoint,
  [switch] $IncludeAppLookup
)

if ($IncludeAppLookup -and $Roles -notcontains 'Application.Read.All') { $Roles += 'Application.Read.All' }

Import-Module Microsoft.Graph.Applications -ErrorAction Stop
Connect-MgGraph -Scopes 'AppRoleAssignment.ReadWrite.All', 'Application.Read.All' -NoWelcome

$graphSp = Get-MgServicePrincipal -Filter "appId eq '00000003-0000-0000-c000-000000000000'"
if (-not $graphSp) { throw 'Microsoft Graph service principal not found in this tenant.' }

foreach ($principalId in $PrincipalIds) {
  $existing = Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $principalId -All
  foreach ($role in $Roles) {
    $appRole = $graphSp.AppRoles | Where-Object { $_.Value -eq $role -and $_.AllowedMemberTypes -contains 'Application' }
    if (-not $appRole) { Write-Warning "Role $role not found on Microsoft Graph"; continue }
    if ($existing | Where-Object { $_.AppRoleId -eq $appRole.Id }) {
      Write-Host "[$principalId] $role already assigned"
      continue
    }
    New-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $principalId -PrincipalId $principalId -ResourceId $graphSp.Id -AppRoleId $appRole.Id | Out-Null
    Write-Host "[$principalId] granted $role"
  }
}
if (-not $SkipSharePoint) {
  $spoSp = Get-MgServicePrincipal -Filter "appId eq '00000003-0000-0ff1-ce00-000000000000'"
  if (-not $spoSp) { throw 'Office 365 SharePoint Online service principal not found in this tenant.' }
  $spoRole = $spoSp.AppRoles | Where-Object { $_.Value -eq 'Sites.FullControl.All' -and $_.AllowedMemberTypes -contains 'Application' }
  foreach ($principalId in $PrincipalIds) {
    $existing = Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $principalId -All
    if ($existing | Where-Object { $_.AppRoleId -eq $spoRole.Id -and $_.ResourceId -eq $spoSp.Id }) {
      Write-Host "[$principalId] SharePoint Sites.FullControl.All already assigned"
      continue
    }
    New-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $principalId -PrincipalId $principalId -ResourceId $spoSp.Id -AppRoleId $spoRole.Id | Out-Null
    Write-Host "[$principalId] granted SharePoint Sites.FullControl.All"
  }
}
Write-Host 'Done. Role assignments can take a few minutes to propagate.'
