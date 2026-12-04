using './main.bicep'

// The defaults are the names infra/scripts/setup/config.ps1 uses, so this file fits both a new
// install and the resource group the scripts built (rg-surgerunner). On an existing setup, see
// "Running it on a setup the scripts built" in README.md before you deploy.
param baseName = 'surgerunner'
param webAppName = 'surgerunner-contoso' // your own name, unused on azurewebsites.net
param planName = 'plan-surgerunner'
param storageAccountName = ''   // '' derives a unique name (new tenant, name taken)
param cosmosAccountName = '' // '' derives a unique name
param planSku = 'P1v3'
param nodeVersion = 'NODE|24-lts'
param jobTimezone = 'America/Los_Angeles'

// Tags for every Azure resource the template creates and for the resource group (its existing
// tags are kept). Your organisation's names and values, for example
// { CostCenter: '1234', Owner: 'IT', Environment: 'Production' }. A redeployment sets each
// resource's tags to exactly these, so change them here rather than in the portal.
// tagsByResource adds tags for one resource type only, e.g. { 'Microsoft.Web/sites': { Tier: 'web' } }.
param tags = {}
param tagsByResource = {}

// Step 1 of infra/MANUAL_SETUP.md: the SurgeRunner sign-in app registration's Application (client) ID.
param clientId = '00000000-0000-0000-0000-000000000000'

// Admin group: give an existing group's object id (always, on a setup the scripts built), or
// leave it empty and list the object ids of the first admins so the template creates surgerunner-admins.
param adminGroupId = ''
param adminMemberIds = []

// Graph sign-in: every site uses its managed identity unless it is listed here. List a site
// after switching it to an app registration (MANUAL_SETUP.md 9a), so a redeploy keeps its
// GRAPH_* settings instead of switching it back. Example: ['dev'].
param appRegistrationSites = []

// Steps 9 and 10 (need Global Administrator). Set both to false on a setup the scripts built:
// step 9 already granted the roles, and step 10's deploy app would be created a second time.
param grantGraphRoles = true
param resolveAppPrincipals = false
param createGitHubDeployIdentity = true
param githubRepository = '' // owner/name of your SurgeRunner repository; '' with createGitHubDeployIdentity = false
param githubEnvironments = ['dev', 'staging', 'production']
