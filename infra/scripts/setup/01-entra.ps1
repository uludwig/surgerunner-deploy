<#
.SYNOPSIS
  Step 1 of infra/MANUAL_SETUP.md: the SurgeRunner sign-in app registration and the admin group.

.DESCRIPTION
  Creates (or completes) the app registration the React client and the API share:
  single tenant, SPA redirect URI http://localhost:3001 (the hostnames are added in step 6),
  Application ID URI api://<client-id>, the access_as_user scope, delegated User.Read, and
  its service principal. Then the SurgeRunner Admins security group and its members.

  Needs: Application Administrator (or Global Administrator) and Groups Administrator.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 1 'Entra ID: the sign-in app and the admin group'

# ---- App registration ----------------------------------------------------
$app = Get-SignInApp
if (-not $app) {
  $app = Invoke-Az ad app create --display-name $Config.SignInAppName --sign-in-audience AzureADMyOrg
  Write-Created "app registration '$($Config.SignInAppName)' (client id $($app.appId))"
} else {
  Write-Kept "app registration '$($Config.SignInAppName)' (client id $($app.appId))"
}
$clientId = $app.appId
$appObjectId = $app.id

$servicePrincipals = Invoke-AzList ad sp list --filter "appId eq '$clientId'"
if ($servicePrincipals.Count -eq 0) {
  Invoke-AzQuiet ad sp create --id $clientId
  Write-Created 'its service principal (enterprise application)'
} else {
  Write-Kept 'its service principal'
}

# The full object, for the Graph PATCHes below (az ad app list trims some properties).
$current = Invoke-Graph GET "/applications/$appObjectId"

# Application ID URI and the local SPA redirect URI.
$patch = @{}
$identifierUri = "api://$clientId"
if (-not ($current.identifierUris -contains $identifierUri)) {
  $patch.identifierUris = @($current.identifierUris) + @($identifierUri)
}
$redirects = @($current.spa.redirectUris)
if (-not ($redirects -contains 'http://localhost:3001')) {
  $patch.spa = @{ redirectUris = $redirects + @('http://localhost:3001') }
}
if ($patch.Count -gt 0) {
  Invoke-Graph PATCH "/applications/$appObjectId" $patch | Out-Null
  Write-Updated "Application ID URI $identifierUri and the localhost redirect URI"
} else {
  Write-Kept "Application ID URI $identifierUri and the localhost redirect URI"
}

# Expose an API: the access_as_user scope the client asks for (api://<client-id>/access_as_user).
$scopes = @($current.api.oauth2PermissionScopes)
if (-not ($scopes | Where-Object { $_.value -eq 'access_as_user' })) {
  $scopes += @{
    id                      = [guid]::NewGuid().ToString()
    value                   = 'access_as_user'
    type                    = 'User'
    isEnabled               = $true
    adminConsentDisplayName = 'Access SurgeRunner as the signed-in user'
    adminConsentDescription = 'Allows SurgeRunner to act as the signed-in user against its own API.'
    userConsentDisplayName  = 'Access SurgeRunner as you'
    userConsentDescription  = 'Allows SurgeRunner to act on your behalf against its own API.'
  }
  Invoke-Graph PATCH "/applications/$appObjectId" @{ api = @{ oauth2PermissionScopes = $scopes } } | Out-Null
  Write-Created 'scope access_as_user'
} else {
  Write-Kept 'scope access_as_user'
}

# Delegated Microsoft Graph User.Read (what the portal adds by default).
$required = @($current.requiredResourceAccess)
$graphEntry = $required | Where-Object { $_.resourceAppId -eq $Script:Ids.MicrosoftGraphAppId }
$hasUserRead = $graphEntry -and ($graphEntry.resourceAccess | Where-Object { $_.id -eq $Script:Ids.GraphUserReadDelegated })
if (-not $hasUserRead) {
  $userRead = @{ id = $Script:Ids.GraphUserReadDelegated; type = 'Scope' }
  if ($graphEntry) {
    $graphEntry.resourceAccess = @($graphEntry.resourceAccess) + @($userRead)
  } else {
    $required += @{ resourceAppId = $Script:Ids.MicrosoftGraphAppId; resourceAccess = @($userRead) }
  }
  Invoke-Graph PATCH "/applications/$appObjectId" @{ requiredResourceAccess = $required } | Out-Null
  Write-Created 'delegated permission User.Read'
} else {
  Write-Kept 'delegated permission User.Read'
}

# ---- Admin group -----------------------------------------------------------
$group = Get-AdminGroup
if (-not $group) {
  $nickname = ($Config.AdminGroupName -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
  $group = Invoke-Az ad group create --display-name $Config.AdminGroupName --mail-nickname $nickname --description 'Members may start SurgeRunner runs and change its settings.'
  Write-Created "security group '$($Config.AdminGroupName)' ($($group.id))"
} else {
  Write-Kept "security group '$($Config.AdminGroupName)' ($($group.id))"
}
foreach ($upn in $Config.AdminGroupMembers) {
  $user = Invoke-Az ad user show --id $upn
  $check = Invoke-Az ad group member check --group $group.id --member-id $user.id
  if ($check.value) {
    Write-Kept "member $upn"
  } else {
    Invoke-AzQuiet ad group member add --group $group.id --member-id $user.id
    Write-Created "member $upn"
  }
}
if ($Config.AdminGroupMembers.Count -eq 0) {
  Write-Host '  ! No members listed in config.ps1 (AdminGroupMembers); add yourself in the portal or re-run after editing.' -ForegroundColor Yellow
}

Write-Host ''
Write-Value 'tenant-id' $Config.TenantId
Write-Value 'client-id' $clientId
Write-Value 'admin-group-id' $group.id
