# SurgeRunner setup: the names and choices every step script uses.
# Edit this file, then run ./setup.ps1 (all steps) or one NN-*.ps1 at a time.
#
# The scripts look everything up in Azure by these names before they create
# anything, so running a step twice is safe: what exists is kept or brought
# in line, what is missing is created. Nothing is stored between runs.

$Config = [ordered]@{
  # ---- Where -------------------------------------------------------------
  SubscriptionId     = ''                     # '' = the subscription `az account show` is on
  Location           = 'westus2'
  ResourceGroup      = 'rg-surgerunner'       # RESOURCE_GROUP in .github/workflows/deploy-*.yml

  # Tags for the resource group and every resource steps 3 to 6 create, as name = value pairs.
  # Your organisation's names and values; quote names with spaces, a value may be ''. Example:
  #   Tags = [ordered]@{ Application = 'SurgeRunner'; Department = 'IT'; 'IT Owner' = 'Jane Doe'; RPO = '24' }
  # Each run adds or updates these and keeps any other tags a resource has. Same as the
  # Bicep's tags parameter (infra/bicep/README.md, "Tags").
  Tags               = [ordered]@{}

  # ---- Step 1: Entra ID ----------------------------------------------------
  SignInAppName      = 'SurgeRunner'          # app registration the React client and the API share
  AdminGroupName     = 'surgerunner-admins'   # members may start runs and change settings
  AdminGroupMembers  = @()                    # UPNs to add, e.g. @('someone@contoso.com')

  # ---- Steps 3 to 6: resources ---------------------------------------------
  # Both names are global to Azure. '' derives surgerunnerlake<8 chars> or
  # surgerunner-cosmos-<8 chars> from the subscription and resource group instead.
  StorageAccountName = ''
  CosmosAccountName  = ''
  LogAnalyticsName   = 'surgerunner-law'
  AppInsightsName    = 'surgerunner-ai'
  DceName            = 'surgerunner-dce'      # data collection endpoint for the server's own logs
  DcrName            = 'surgerunner-logs-dcr' # data collection rule: Custom-SurgeRunnerLogs_CL -> SurgeRunnerLogs_CL
  PlanName           = 'plan-surgerunner'
  PlanSku            = 'P1v3'                 # P0v3 for a pilot, P1v3 for tenant-wide crawls
  WebAppName         = ''      # APP_NAME in the deploy workflows; unique on azurewebsites.net; '' derives surgerunner-<8 chars>
  NodeRuntime        = 'NODE|24-lts'          # 24 LTS; 26 is still preview on App Service Linux
  JobTimezone        = 'America/Los_Angeles'  # IANA zone the cron schedules are read in

  # ---- Steps 7 and 9: optional features -----------------------------------
  # $true lets the principal-access module look apps up in Entra: step 9 grants the read-only
  # Graph permission Application.Read.All and step 7 sets PRINCIPAL_ACCESS_RESOLVE_APPS=true.
  # $false (the default): app ids are still searched, just not confirmed or named.
  ResolveAppPrincipals = $false

  # ---- Step 9a (optional, graph-app-registration.ps1) -----------------------
  # The app registration a slot signs in as instead of its managed identity, when something
  # needs a real application id (SharePoint service prioritization). Created when missing;
  # pass -ClientId to the script to use an existing registration instead.
  DataAppName        = 'SurgeRunner data'

  # ---- Step 10: GitHub -----------------------------------------------------
  GitHubRepository   = ''  # owner/name exactly as GitHub shows it; '' skips step 10 (package installs)
  DeployAppName      = 'SurgeRunner GitHub deploy'
  GitHubEnvironments = @('dev', 'staging', 'production')
}
