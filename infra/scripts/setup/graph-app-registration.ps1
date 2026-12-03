<#
.SYNOPSIS
  Step 9a of infra/MANUAL_SETUP.md (optional): one slot reads the tenant as an app registration with a certificate instead of its managed identity.

.DESCRIPTION
  Does for one slot what section 9a does by hand:

    1. finds the app registration (by -ClientId, or by the name DataAppName in config.ps1) or creates it,
       with its service principal;
    2. lists the application permissions on it (API permissions in the portal) and grants them, which is
       what "Grant admin consent" does: Microsoft Graph User.Read.All, GroupMember.Read.All, Files.Read.All,
       Sites.Read.All, Reports.Read.All (and Application.Read.All with ResolveAppPrincipals in config.ps1),
       and SharePoint Sites.FullControl.All;
    3. makes a self-signed certificate with openssl, uploads the public half to the app registration
       (existing certificates and secrets are kept), and deletes the private key file when it is done;
    4. sets GRAPH_AUTH_TYPE=clientCertificate, GRAPH_CLIENT_ID and GRAPH_CLIENT_CERTIFICATE on the slot
       as deployment slot settings, and restarts the slot.

  Safe to run again: permissions already granted are kept, and a slot that already signs in as this app
  registration keeps its certificate unless -RenewCertificate is given.

  It is not part of setup.ps1; run it on its own. Needs: Global Administrator or Privileged Role
  Administrator (the grants), Contributor on the web app (the settings), and openssl (Cloud Shell has it).

.PARAMETER Slot
  dev, staging or production. Default: dev.

.PARAMETER ClientId
  Application (client) ID of an existing app registration to use, for example the one made for local
  development. Without it the registration named DataAppName in config.ps1 ('SurgeRunner data') is
  used, and created when it does not exist.

.PARAMETER CertificateDays
  How long the new certificate is valid. Default: 365.

.PARAMETER RenewCertificate
  Make and install a new certificate even when the slot already has one for this app registration.

.PARAMETER SkipSlotSettings
  Only the app registration and its permissions; no certificate, no app settings, no restart.

.EXAMPLE
  ./graph-app-registration.ps1 -Slot dev
.EXAMPLE
  ./graph-app-registration.ps1 -Slot dev -ClientId 00000000-0000-0000-0000-000000000000
.EXAMPLE
  ./graph-app-registration.ps1 -Slot dev -RenewCertificate
#>
param(
  [ValidateSet('dev', 'staging', 'production')] [string] $Slot = 'dev',
  [string] $ClientId = '',
  [ValidateRange(1, 730)] [int] $CertificateDays = 365,
  [switch] $RenewCertificate,
  [switch] $SkipSlotSettings
)
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Host ''
Write-Host '== Step 9a. An app registration instead of the managed identity' -ForegroundColor Cyan

$slotName = if ($Slot -eq 'production') { '' } else { $Slot }
$slotArgs = Get-SlotArguments $slotName
$label = Get-SiteLabel $slotName
$appName = if ($Config.Contains('DataAppName') -and $Config.DataAppName) { $Config.DataAppName } else { 'SurgeRunner data' }

# ---- 1. The app registration and its service principal ---------------------------
if ($ClientId) {
  $apps = Invoke-AzList ad app list --app-id $ClientId
  if ($apps.Count -ne 1) { throw "No app registration with Application (client) ID $ClientId in this tenant." }
  $app = $apps[0]
  Write-Kept "app registration '$($app.displayName)' (client id $($app.appId))"
} else {
  $apps = Invoke-AzList ad app list --display-name $appName --query "[?displayName=='$appName']"
  if ($apps.Count -gt 1) { throw "More than one app registration is named '$appName'. Pass -ClientId to say which one." }
  if ($apps.Count -eq 1) {
    $app = $apps[0]
    Write-Kept "app registration '$appName' (client id $($app.appId))"
  } else {
    $app = Invoke-Az ad app create --display-name $appName --sign-in-audience AzureADMyOrg
    Write-Created "app registration '$appName' (client id $($app.appId))"
  }
}
$signInApp = Get-SignInApp
if ($signInApp -and $signInApp.appId -eq $app.appId) {
  throw "That is the sign-in app registration '$($Config.SignInAppName)'. Use a registration of its own for the data permissions."
}

$servicePrincipals = Invoke-AzList ad sp list --filter "appId eq '$($app.appId)'"
if ($servicePrincipals.Count -eq 1) {
  $servicePrincipal = $servicePrincipals[0]
  Write-Kept 'its service principal (enterprise application)'
} else {
  $servicePrincipal = Invoke-Az ad sp create --id $app.appId
  Write-Created 'its service principal (enterprise application)'
}

# ---- 2. Application permissions: listed on the registration, then granted --------
$graphServicePrincipal = Invoke-Az ad sp show --id $Script:Ids.MicrosoftGraphAppId
$sharePointServicePrincipal = Invoke-Az ad sp show --id $Script:Ids.SharePointOnlineAppId

$graphRoleValues = @($Script:GraphAppRoles | ForEach-Object { $_.Value })
if (Test-AppPrincipalLookup) { $graphRoleValues += $Script:AppLookupGraphRole.Value }

# One entry per permission: the API it belongs to, its name and its id in this tenant.
$wanted = @()
foreach ($value in $graphRoleValues) {
  $appRole = $graphServicePrincipal.appRoles | Where-Object { $_.value -eq $value -and $_.allowedMemberTypes -contains 'Application' } | Select-Object -First 1
  if (-not $appRole) { throw "Microsoft Graph application role $value not found." }
  $wanted += @{ Api = 'Microsoft Graph'; ResourceAppId = $Script:Ids.MicrosoftGraphAppId; ResourceId = $graphServicePrincipal.id; Value = $value; RoleId = $appRole.id }
}
foreach ($value in $Script:SharePointAppRoles) {
  $appRole = $sharePointServicePrincipal.appRoles | Where-Object { $_.value -eq $value -and $_.allowedMemberTypes -contains 'Application' } | Select-Object -First 1
  if (-not $appRole) { throw "SharePoint application role $value not found on Office 365 SharePoint Online." }
  $wanted += @{ Api = 'SharePoint'; ResourceAppId = $Script:Ids.SharePointOnlineAppId; ResourceId = $sharePointServicePrincipal.id; Value = $value; RoleId = $appRole.id }
}

# The list under API permissions. Everything already on the registration is kept as it is.
$access = @()
$existingAccess = @()
if ($app.PSObject.Properties['requiredResourceAccess'] -and $app.requiredResourceAccess) { $existingAccess = @($app.requiredResourceAccess) }
foreach ($existing in $existingAccess) {
  $access += @{
    resourceAppId  = $existing.resourceAppId
    resourceAccess = @($existing.resourceAccess | ForEach-Object { @{ id = $_.id; type = $_.type } })
  }
}
$listed = 0
foreach ($permission in $wanted) {
  $entry = $access | Where-Object { $_.resourceAppId -eq $permission.ResourceAppId } | Select-Object -First 1
  if (-not $entry) {
    $entry = @{ resourceAppId = $permission.ResourceAppId; resourceAccess = @() }
    $access += $entry
  }
  if (@($entry.resourceAccess | Where-Object { $_.id -eq $permission.RoleId -and $_.type -eq 'Role' }).Count -eq 0) {
    $entry.resourceAccess = @($entry.resourceAccess) + @{ id = $permission.RoleId; type = 'Role' }
    $listed++
  }
}
if ($listed -gt 0) {
  $file = ConvertTo-JsonFile $access
  try {
    Invoke-AzQuiet ad app update --id $app.id --required-resource-accesses "@$file"
  } finally { Remove-Item $file -ErrorAction SilentlyContinue }
  Write-Updated "API permissions on the registration: $listed added"
} else {
  Write-Kept 'API permissions on the registration'
}

# The grant itself (what "Grant admin consent" does for application permissions).
$assigned = @((Invoke-Graph GET "/servicePrincipals/$($servicePrincipal.id)/appRoleAssignments").value)
foreach ($permission in $wanted) {
  if (@($assigned | Where-Object { $_.appRoleId -eq $permission.RoleId -and $_.resourceId -eq $permission.ResourceId }).Count -gt 0) {
    Write-Kept "$($permission.Api) $($permission.Value)"
  } else {
    Invoke-Graph POST "/servicePrincipals/$($servicePrincipal.id)/appRoleAssignments" @{
      principalId = $servicePrincipal.id; resourceId = $permission.ResourceId; appRoleId = $permission.RoleId
    } | Out-Null
    Write-Created "$($permission.Api) $($permission.Value)"
  }
}

if ($SkipSlotSettings) {
  Write-Host ''
  Write-Value 'GRAPH_CLIENT_ID' $app.appId
  Write-Host '  -SkipSlotSettings: no certificate made and no app settings changed.'
  return
}

# ---- 3 and 4. Certificate, app settings, restart -------------------------------
$web = Get-ResourceInGroup 'webapp list' $Config.WebAppName
if (-not $web) { throw "Web app $($Config.WebAppName) not found; run 06-appservice.ps1 first." }

$listArgs = @('webapp', 'config', 'appsettings', 'list', '--resource-group', $Config.ResourceGroup, '--name', $Config.WebAppName) + $slotArgs
$current = Invoke-AzList @listArgs
$currentValue = @{}
foreach ($setting in $current) { $currentValue[$setting.name] = [string] $setting.value }
$alreadySet = ($currentValue['GRAPH_AUTH_TYPE'] -eq 'clientCertificate') -and ($currentValue['GRAPH_CLIENT_ID'] -eq $app.appId) -and [bool] $currentValue['GRAPH_CLIENT_CERTIFICATE']

if ($alreadySet -and -not $RenewCertificate) {
  Write-Kept "$label`: signs in as this app registration with a certificate (-RenewCertificate replaces it)"
} else {
  if (-not (Get-Command openssl -ErrorAction SilentlyContinue)) { throw 'openssl is not installed. Run this in Azure Cloud Shell, or install OpenSSL and try again.' }
  $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ('surgerunner-cert-' + [guid]::NewGuid().ToString('n'))
  New-Item -ItemType Directory -Path $workDir | Out-Null
  $keyPath = Join-Path $workDir 'surgerunner-data.key'
  $certPath = Join-Path $workDir 'surgerunner-data.crt'
  $settingsFile = $null
  try {
    # The subject is only a label; characters that have a meaning in -subj are replaced.
    $subjectName = ([string] $app.displayName) -replace '[^A-Za-z0-9 ._()-]', '-'
    & openssl req -x509 -newkey rsa:2048 -nodes -days $CertificateDays -subj "/CN=$subjectName" -keyout $keyPath -out $certPath 2>$null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $keyPath) -or -not (Test-Path $certPath)) { throw 'openssl could not make the certificate.' }
    $expires = (Get-Date).ToUniversalTime().AddDays($CertificateDays)
    Write-Created "certificate CN=$subjectName, valid until $($expires.ToString('yyyy-MM-dd'))"

    # Only the public certificate goes to Entra. --append keeps the credentials that are there.
    $displayName = "SurgeRunner $label $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd'))"
    $endDate = $expires.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ss+00:00')
    Invoke-AzQuiet ad app credential reset --id $app.appId --cert "@$certPath" --append --display-name $displayName --end-date $endDate
    Write-Created "certificate on the app registration ('$displayName')"

    # Private key and certificate, PEM, base64 on one line: what GRAPH_CLIENT_CERTIFICATE takes.
    $pem = (Get-Content $keyPath -Raw) + "`n" + (Get-Content $certPath -Raw)
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($pem))
    $settingsFile = ConvertTo-JsonFile @(
      @{ name = 'GRAPH_AUTH_TYPE'; value = 'clientCertificate'; slotSetting = $true }
      @{ name = 'GRAPH_CLIENT_ID'; value = $app.appId; slotSetting = $true }
      @{ name = 'GRAPH_CLIENT_CERTIFICATE'; value = $encoded; slotSetting = $true }
    )
    Invoke-AzQuiet webapp config appsettings set --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs --slot-settings "@$settingsFile"
    Write-Updated "$label`: GRAPH_AUTH_TYPE, GRAPH_CLIENT_ID, GRAPH_CLIENT_CERTIFICATE (deployment slot settings)"
  } finally {
    if ($settingsFile) { Remove-Item $settingsFile -ErrorAction SilentlyContinue }
    Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
  }

  Invoke-AzQuiet webapp restart --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs
  Write-Updated "$label restarted"
}

$siteHost = Get-SiteHost $slotName
Write-Host ''
Write-Value 'GRAPH_CLIENT_ID' $app.appId
Write-Host "  Check: sign in to https://$siteHost, Admin > Health shows the graph check as 'token acquired (client certificate)'."
Write-Host '  New grants can take a few minutes; if the first run is refused, wait and restart the slot.'
Write-Host '  Left by hand (infra/MANUAL_SETUP.md, 9a): the Power BI group and workspace, and the service prioritization entry.'
