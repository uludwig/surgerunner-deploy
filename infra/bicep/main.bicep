// SurgeRunner, one-command CLI setup: azure.bicep (the Azure resources) plus
// entra.bicep (Graph role grants and the GitHub deployment identity), and the
// admin group when none is given. Run as a Global Administrator who is also
// Owner of the resource group:
//
//   az group create -n rg-surgerunner -l westus2
//   az deployment group create -g rg-surgerunner -f infra/bicep/main.bicep -p infra/bicep/main.bicepparam
//
// The "Deploy to Azure" button uses azure.bicep alone, followed by the
// step3Command command it prints (entra.bicep). See README.md in this folder.
targetScope = 'resourceGroup'

extension microsoftGraphV1

@description('Prefix for every resource name (lowercase letters and digits).')
@minLength(3)
@maxLength(12)
param baseName string = 'surgerunner'

@description('Web app name; the deploy workflows name it in APP_NAME.')
param webAppName string = '${baseName}-app'

@description('Azure region; defaults to the resource group location.')
param location string = resourceGroup().location

@description('App Service plan name (config.ps1 PlanName).')
param planName string = 'plan-${baseName}'

@description('Storage account (data lake) name, global to Azure. Empty derives a unique one from the resource group.')
param storageAccountName string = '${baseName}lake'

@description('Cosmos DB account name, global to Azure. Empty derives a unique one from the resource group.')
param cosmosAccountName string = '${baseName}-cosmos'

@description('App Service plan SKU: P0v3 for a pilot, P1v3 for tenant-wide crawls.')
@allowed(['P0v3', 'P1v3', 'P2v3'])
param planSku string = 'P1v3'

@description('Sites switched to an app registration for Graph and SharePoint (MANUAL_SETUP.md 9a): any of prod, dev, staging. Their GRAPH_* settings are kept as they are; the others use their managed identity.')
@allowed(['prod', 'dev', 'staging'])
param appRegistrationSites array = []

@description('Linux runtime. 24-lts is the supported LTS; 26 is preview.')
param nodeVersion string = 'NODE|24-lts'

@description('Application (client) id of the SurgeRunner sign-in app registration.')
param clientId string

@description('Object id of an existing admin group. Leave empty to create <baseName>-admins with adminMemberIds as members.')
param adminGroupId string = ''

@description('Object ids of the users to put in the admin group when the template creates it.')
param adminMemberIds string[] = []

@description('IANA time zone the cron schedules are read in.')
param jobTimezone string = 'America/Los_Angeles'

@description('Grant the Microsoft Graph application roles and SharePoint Sites.FullControl.All to the three managed identities (needs Global Administrator).')
param grantGraphRoles bool = true

@description('Let the principal-access module look apps up by id: grants Graph Application.Read.All and sets PRINCIPAL_ACCESS_RESOLVE_APPS=true.')
param resolveAppPrincipals bool = false

@description('Create the GitHub deployment identity, its federated credentials and its role on the web app.')
param createGitHubDeployIdentity bool = true

@description('GitHub repository the workflows run in, as owner/name, exactly as GitHub shows it. Required when createGitHubDeployIdentity is true.')
param githubRepository string = ''

@description('GitHub environments the deploy workflows use; one federated credential each.')
param githubEnvironments string[] = ['dev', 'staging', 'production']

@description('Tags for every Azure resource azure.bicep creates and for the resource group, as name-value pairs. Entra objects (admin group, deploy app, role grants) cannot carry Azure tags.')
param tags object = {}

@description('Extra tags per resource type, merged over tags: {"Microsoft.Web/sites": {"Tier": "web"}}.')
param tagsByResource object = {}

var createAdminGroup = empty(adminGroupId)

resource adminGroup 'Microsoft.Graph/groups@v1.0' = if (createAdminGroup) {
  uniqueName: '${baseName}-admins'
  displayName: '${baseName}-admins' // the name 01-entra.ps1 gives it (config.ps1 AdminGroupName)
  description: 'May start SurgeRunner runs and change its settings.'
  mailNickname: '${baseName}-admins'
  mailEnabled: false
  securityEnabled: true
  members: { relationships: adminMemberIds, relationshipSemantics: 'append' }
}

module azure './azure.bicep' = {
  name: 'surgerunner-azure'
  params: {
    baseName: baseName
    webAppName: webAppName
    location: location
    planName: planName
    storageAccountName: storageAccountName
    cosmosAccountName: cosmosAccountName
    planSku: planSku
    appRegistrationSites: appRegistrationSites
    nodeVersion: nodeVersion
    clientId: clientId
    adminGroupId: createAdminGroup ? adminGroup!.id : adminGroupId
    jobTimezone: jobTimezone
    resolveAppPrincipals: resolveAppPrincipals
    githubRepository: githubRepository
    tags: tags
    tagsByResource: tagsByResource
  }
}

module entra './entra.bicep' = {
  name: 'surgerunner-entra'
  params: {
    webAppName: azure.outputs.webAppName
    prodPrincipalId: azure.outputs.prodPrincipalId
    devPrincipalId: azure.outputs.devPrincipalId
    stagingPrincipalId: azure.outputs.stagingPrincipalId
    grantGraphRoles: grantGraphRoles
    resolveAppPrincipals: resolveAppPrincipals
    createGitHubDeployIdentity: createGitHubDeployIdentity
    githubRepository: githubRepository
    githubEnvironments: githubEnvironments
  }
}

output webAppName string = azure.outputs.webAppName
output prodHost string = azure.outputs.prodHost
output devHost string = azure.outputs.devHost
output stagingHost string = azure.outputs.stagingHost
output prodPrincipalId string = azure.outputs.prodPrincipalId
output devPrincipalId string = azure.outputs.devPrincipalId
output stagingPrincipalId string = azure.outputs.stagingPrincipalId
output cosmosAccount string = azure.outputs.cosmosAccount
output cosmosEndpoint string = azure.outputs.cosmosEndpoint
output lakeDfsUrl string = azure.outputs.lakeDfsUrl
output appInsightsConnectionString string = azure.outputs.appInsightsConnectionString
output adminGroupId string = azure.outputs.adminGroupId
output tenantId string = azure.outputs.tenantId
output subscriptionId string = azure.outputs.subscriptionId
@description('AZURE_CLIENT_ID for the GitHub repository secrets (empty when createGitHubDeployIdentity is false).')
output deployClientId string = entra.outputs.deployClientId
