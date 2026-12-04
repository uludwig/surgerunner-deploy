<#
.SYNOPSIS
  Step 6 of infra/MANUAL_SETUP.md: the App Service plan, the web app, the dev and staging slots, and their common configuration.

.DESCRIPTION
  Creates what is missing and brings the site and both slots to the same state: Node runtime,
  HTTPS only, always on, HTTP/2, TLS 1.2, FTP off, startup command `npm start`, health check
  /server/ready, basic-auth publishing off, system-assigned identity. Then adds the three
  hostnames as SPA redirect URIs on the sign-in app registration from step 1.
#>
. (Join-Path $PSScriptRoot 'common.ps1')
Initialize-Setup
Write-Step 6 'App Service plan, web app and slots'

# ---- Plan ----------------------------------------------------------------
$plan = Get-ResourceInGroup 'appservice plan list' $Config.PlanName
if (-not $plan) {
  $plan = Invoke-Az appservice plan create --name $Config.PlanName --resource-group $Config.ResourceGroup --location $Config.Location --is-linux --sku $Config.PlanSku
  Write-Created "App Service plan $($Config.PlanName) ($($Config.PlanSku), Linux)"
} else {
  Write-Kept "App Service plan $($Config.PlanName) ($($plan.sku.name), Linux)"
  if ($plan.sku.name -ne $Config.PlanSku) {
    Write-Host "  ! The plan is $($plan.sku.name) and config.ps1 says $($Config.PlanSku). Nothing is resized; step 7 sizes DuckDB from the plan as it is. Run 'az appservice plan update --sku' yourself if you meant to change it." -ForegroundColor Yellow
  }
}
Add-SetupTag $plan.id "App Service plan $($Config.PlanName)"

# ---- Web app ---------------------------------------------------------------
$web = Get-ResourceInGroup 'webapp list' $Config.WebAppName
if (-not $web) {
  $runtime = $Config.NodeRuntime.Replace('|', ':')   # az webapp create spells it NODE:24-lts
  $web = Invoke-Az webapp create --name $Config.WebAppName --resource-group $Config.ResourceGroup --plan $Config.PlanName --runtime $runtime --https-only true
  Write-Created "web app $($Config.WebAppName) ($runtime)"
} else {
  Write-Kept "web app $($Config.WebAppName)"
}

# ---- Slots (nothing cloned; step 7 sets every setting on each site explicitly) ----
$existingSlots = Invoke-AzList webapp deployment slot list --resource-group $Config.ResourceGroup --name $Config.WebAppName --query '[].name'
foreach ($slot in $Script:Slots) {
  if ($existingSlots -contains $slot) {
    Write-Kept "slot $slot"
  } else {
    Invoke-AzQuiet webapp deployment slot create --resource-group $Config.ResourceGroup --name $Config.WebAppName --slot $slot
    Write-Created "slot $slot"
  }
}

# ---- The same configuration on the site and on each slot -----------------------
$healthFile = ConvertTo-JsonFile @{ healthCheckPath = '/server/ready' }
try {
  foreach ($slot in (Get-SiteSlots)) {
    $slotArgs = Get-SlotArguments $slot
    $label = Get-SiteLabel $slot
    Invoke-AzQuiet webapp update --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs --https-only true
    Invoke-AzQuiet webapp config set --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs `
      --linux-fx-version $Config.NodeRuntime --always-on true --http20-enabled true --min-tls-version 1.2 `
      --ftps-state Disabled --startup-file 'npm start' --generic-configurations "@$healthFile"
    # Application logging to the file system, so Monitoring → Log stream shows the console output.
    Invoke-AzQuiet webapp log config --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs `
      --docker-container-logging filesystem
    $identity = Invoke-Az webapp identity assign --resource-group $Config.ResourceGroup --name $Config.WebAppName @slotArgs
    # Basic-auth publishing off (FTP and SCM): the workflows deploy with OpenID Connect (step 10).
    $parent = if ($slot) { "sites/$($Config.WebAppName)/slots/$slot" } else { "sites/$($Config.WebAppName)" }
    foreach ($policy in @('ftp', 'scm')) {
      Invoke-AzQuiet resource update --resource-group $Config.ResourceGroup --namespace Microsoft.Web --parent $parent `
        --resource-type basicPublishingCredentialsPolicies --name $policy --set properties.allow=false
    }
    $siteId = if ($slot) { "$($web.id)/slots/$slot" } else { $web.id }
    Add-SetupTag $siteId $label
    Write-Updated "$label`: $($Config.NodeRuntime), HTTPS only, always on, HTTP/2, TLS 1.2, FTP off, startup 'npm start', health check /server/ready, container logs to file system, basic auth off, identity $($identity.principalId)"
  }
} finally {
  Remove-Item $healthFile -ErrorAction SilentlyContinue
}

# ---- Redirect URIs on the sign-in app (the end of step 6 in the guide) -----------
$app = Get-SignInApp
if ($app) {
  $current = Invoke-Graph GET "/applications/$($app.id)"
  $redirects = @($current.spa.redirectUris)
  $wanted = @(foreach ($slot in (Get-SiteSlots)) { "https://$(Get-SiteHost $slot)" })
  $missing = @($wanted | Where-Object { $redirects -notcontains $_ })
  if ($missing.Count -gt 0) {
    Invoke-Graph PATCH "/applications/$($app.id)" @{ spa = @{ redirectUris = $redirects + $missing } } | Out-Null
    Write-Updated "SPA redirect URIs on '$($Config.SignInAppName)': $($missing -join ', ')"
  } else {
    Write-Kept "SPA redirect URIs on '$($Config.SignInAppName)'"
  }
} else {
  Write-Host "  ! App registration '$($Config.SignInAppName)' not found. Run 01-entra.ps1, then this step again to add the redirect URIs." -ForegroundColor Yellow
}

Write-Host ''
foreach ($slot in (Get-SiteSlots)) {
  $label = if ($slot) { $slot } else { 'prod' }
  Write-Value "$label-host" (Get-SiteHost $slot)
  Write-Value "$label-principal-id" (Get-SiteIdentity $slot)
}
