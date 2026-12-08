// SurgeRunner Entra pieces: setup steps 9 and 10 (Azure side), as numbered in
// infra/MANUAL_SETUP.md, through the Microsoft Graph Bicep extension
// (bicepconfig.json next to this file). Run after azure.bicep, by a Global
// Administrator who is also Owner of the resource group: the step3Command output
// of azure.bicep is the exact command. main.bicep runs both in one go.
targetScope = 'resourceGroup'

extension microsoftGraphV1

@description('The web app azure.bicep created.')
param webAppName string

@description('Object id of the production site identity (azure.bicep output prodPrincipalId).')
param prodPrincipalId string

@description('Object id of the dev slot identity (azure.bicep output devPrincipalId).')
param devPrincipalId string

@description('Object id of the staging slot identity (azure.bicep output stagingPrincipalId).')
param stagingPrincipalId string

@description('Grant the Microsoft Graph application roles and SharePoint Sites.FullControl.All to the three identities (setup step 9).')
param grantGraphRoles bool = true

@description('Also grant Graph Application.Read.All (read-only), so the principal-access module can look apps up by id (with PRINCIPAL_ACCESS_RESOLVE_APPS=true).')
param resolveAppPrincipals bool = false

@description('Create the GitHub deployment identity, its federated credentials and its role on the web app (setup step 10, items 1 to 3).')
param createGitHubDeployIdentity bool = true

@description('GitHub repository the workflows run in, as owner/name, exactly as GitHub shows it (the subject match is case-sensitive).')
param githubRepository string = ''

@description('GitHub environments the deploy workflows use; one federated credential each.')
param githubEnvironments string[] = ['dev', 'staging', 'production']

@description('Entra uniqueName of the deployment app registration; one per web app, so two installs in one tenant never share it.')
param deployAppUniqueName string = '${webAppName}-github-deploy'

var principalIds = [prodPrincipalId, devPrincipalId, stagingPrincipalId]

resource web 'Microsoft.Web/sites@2023-12-01' existing = {
  name: webAppName
}

// ---------------------------------------------------------------------------
// Step 9: Microsoft Graph application roles for the three identities
// ---------------------------------------------------------------------------
// Well-known app role ids on the Microsoft Graph service principal (the same
// in every tenant). Read-only; write modules will add theirs later.
var graphAppRoles = [
  { value: 'User.Read.All', id: 'df021288-bdef-4463-88db-98f22de89214' }
  { value: 'GroupMember.Read.All', id: '98830695-27a2-44f7-8c18-0c3ebc9698f6' }
  { value: 'Files.Read.All', id: '01d4889c-1287-42c6-ac1f-5d1e02578ef6' }
  { value: 'Sites.Read.All', id: '332a536c-c7ef-4017-ab91-336970924f0d' }
  { value: 'Reports.Read.All', id: '230c1aed-a721-4c5d-9cb4-a90514e508ef' }
]

resource graphServicePrincipal 'Microsoft.Graph/servicePrincipals@v1.0' existing = {
  appId: '00000003-0000-0000-c000-000000000000'
}

resource graphRoles 'Microsoft.Graph/appRoleAssignedTo@v1.0' = [for i in range(0, length(principalIds) * length(graphAppRoles)): if (grantGraphRoles) {
  appRoleId: graphAppRoles[i % length(graphAppRoles)].id
  principalId: principalIds[i / length(graphAppRoles)]
  resourceId: graphServicePrincipal.id
}]

// Optional: Graph Application.Read.All for the principal-access module's app lookup.
// Looked up by value, like the SharePoint role below.
resource appLookupRoles 'Microsoft.Graph/appRoleAssignedTo@v1.0' = [for principalId in principalIds: if (grantGraphRoles && resolveAppPrincipals) {
  appRoleId: filter(graphServicePrincipal.appRoles, r => r.value == 'Application.Read.All')[0].id
  principalId: principalId
  resourceId: graphServicePrincipal.id
}]

// SharePoint (Office 365 SharePoint Online) Sites.FullControl.All, part of step 9: SharePoint REST
// for what Graph cannot do (site-admin writes site collection administrators; site inventory,
// principal access and the OneDrive report's sharing link dates read with it). Looked up by value.
resource sharePointServicePrincipal 'Microsoft.Graph/servicePrincipals@v1.0' existing = {
  appId: '00000003-0000-0ff1-ce00-000000000000'
}

resource siteAdminRoles 'Microsoft.Graph/appRoleAssignedTo@v1.0' = [for principalId in principalIds: if (grantGraphRoles) {
  appRoleId: filter(sharePointServicePrincipal.appRoles, r => r.value == 'Sites.FullControl.All')[0].id
  principalId: principalId
  resourceId: sharePointServicePrincipal.id
}]

// ---------------------------------------------------------------------------
// Step 10 (Azure side): the GitHub deployment identity
// ---------------------------------------------------------------------------
resource deployApp 'Microsoft.Graph/applications@v1.0' = if (createGitHubDeployIdentity) {
  uniqueName: deployAppUniqueName
  displayName: 'SurgeRunner GitHub deploy'
  signInAudience: 'AzureADMyOrg'
}

resource deployServicePrincipal 'Microsoft.Graph/servicePrincipals@v1.0' = if (createGitHubDeployIdentity) {
  appId: deployApp!.appId
}

// One credential per GitHub environment: GitHub mints a token for a run in
// that environment and Entra exchanges it for this identity. No secret.
// One at a time: Graph refuses simultaneous writes to one application
// ("Request contains a property with duplicate values").
@batchSize(1)
resource deployFederatedCredentials 'Microsoft.Graph/applications/federatedIdentityCredentials@v1.0' = [for env in githubEnvironments: if (createGitHubDeployIdentity) {
  name: '${deployApp!.uniqueName}/github-${env}'
  description: 'GitHub Actions, ${githubRepository}, environment ${env}'
  issuer: 'https://token.actions.githubusercontent.com'
  subject: 'repo:${githubRepository}:environment:${env}'
  audiences: ['api://AzureADTokenExchange']
}]

// Website Contributor on the web app only: deploy code and swap slots, nothing else.
var websiteContributor = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'de139f84-1756-47ae-9be6-808fbbe84772')

resource deployRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (createGitHubDeployIdentity) {
  name: guid(web.id, deployAppUniqueName, 'website-contributor')
  scope: web
  properties: { roleDefinitionId: websiteContributor, principalId: deployServicePrincipal!.id, principalType: 'ServicePrincipal' }
}

@description('AZURE_CLIENT_ID for the GitHub repository secrets (empty when createGitHubDeployIdentity is false).')
output deployClientId string = createGitHubDeployIdentity ? deployApp!.appId : ''
output tenantId string = tenant().tenantId
output subscriptionId string = subscription().subscriptionId
