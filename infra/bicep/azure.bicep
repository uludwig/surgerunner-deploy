// SurgeRunner Azure resources: setup steps 2 to 8 (as numbered in infra/MANUAL_SETUP.md). Plain
// Azure Resource Manager only, so the compiled template works behind a
// "Deploy to Azure" button (the portal's custom deployment) as well as from
// the CLI. The Entra pieces (Graph role grants, GitHub deployment identity)
// are in entra.bicep; main.bicep composes both for a one-command CLI setup.
//
// The deployer needs Owner on the resource group: the template assigns roles.
targetScope = 'resourceGroup'

@description('Prefix for every resource name (lowercase letters and digits).')
@minLength(3)
@maxLength(12)
param baseName string = 'surgerunner'

@description('Web app name; the deploy workflows name it in APP_NAME. Must be unused on azurewebsites.net.')
param webAppName string = '${baseName}-app'

@description('Azure region; defaults to the resource group location.')
param location string = resourceGroup().location

// The names below match infra/scripts/setup/config.ps1, so the template can run against a
// resource group the scripts built (rg-surgerunner) and update those resources in place.
@description('App Service plan name (config.ps1 PlanName).')
param planName string = 'plan-${baseName}'

@description('Storage account (data lake) name, global to Azure (config.ps1 StorageAccountName). Empty derives <baseName>lake plus a suffix unique to the resource group.')
param storageAccountName string = '${baseName}lake'

@description('Cosmos DB account name, global to Azure (config.ps1 CosmosAccountName). Empty derives <baseName>-cosmos- plus a suffix unique to the resource group.')
param cosmosAccountName string = '${baseName}-cosmos'

@description('App Service plan SKU: P0v3 for a pilot, P1v3 for tenant-wide crawls.')
@allowed(['P0v3', 'P1v3', 'P2v3'])
param planSku string = 'P1v3'

@description('Sites that sign in to Graph and SharePoint as an app registration instead of their managed identity (MANUAL_SETUP.md 9a, graph-app-registration.ps1): any of prod, dev, staging. The template keeps their GRAPH_AUTH_TYPE, GRAPH_CLIENT_ID, GRAPH_CLIENT_CERTIFICATE and GRAPH_CLIENT_SECRET as they are; every other site gets GRAPH_AUTH_TYPE=managedSystemIdentity. List only a site that already exists.')
@allowed(['prod', 'dev', 'staging'])
param appRegistrationSites array = []

@description('Linux runtime. 24-lts is the supported LTS; 26 is preview.')
param nodeVersion string = 'NODE|24-lts'

@description('Entra tenant id.')
param tenantId string = subscription().tenantId

@description('Application (client) id of the SurgeRunner sign-in app registration.')
param clientId string

@description('Object id of the Entra security group whose members are SurgeRunner admins.')
param adminGroupId string

@description('IANA time zone the cron schedules are read in.')
param jobTimezone string = 'America/Los_Angeles'

@description('PRINCIPAL_ACCESS_RESOLVE_APPS: let the principal-access module look apps up by id (needs Graph Application.Read.All, granted by entra.bicep).')
param resolveAppPrincipals bool = false

@description('How the application code reaches the web app: github (a SurgeRunner repository whose deploy workflows deploy it, through the GitHub deploy identity entra.bicep creates) or package (a package link from the SurgeRunner publisher, deployed with one command, no deploy identity). Only changes the next-step outputs.')
@allowed(['github', 'package'])
param codeDelivery string = 'github'

@description('GitHub repository the deploy workflows run in (owner/name), used in the next-step output. Empty leaves a placeholder in the command.')
param githubRepository string = ''

@description('Where the published templates live; the next-step output points at entraTemplate.json there.')
param deployRepoBaseUrl string = 'https://raw.githubusercontent.com/uludwig/surgerunner-deploy/main'

@description('Tags for every Azure resource this template creates and for the resource group, as name-value pairs, for example {"CostCenter": "1234", "Owner": "IT"}. A redeployment sets each resource\'s tags to exactly these (the resource group keeps tags it already has), so keep them in the parameters rather than adding them by hand.')
param tags object = {}

@description('Extra tags per resource type, merged over tags for that type, in the shape the portal wizard\'s Tags step returns: {"Microsoft.Web/sites": {"Tier": "web"}}. The web app\'s slots take the Microsoft.Web/sites entry.')
param tagsByResource object = {}

var slots = ['dev', 'staging']
var lakeZones = ['raw', 'curated', 'latest']
var cosmosDatabases = ['${baseName}-prod', '${baseName}-staging', '${baseName}-dev']
// Must match COSMOS_PARTITION_KEYS in shared/src/constants (partition keys are fixed once created).
var cosmosContainers = [
  { name: 'settings', pk: '/id' }
  { name: 'runs', pk: '/module' }
  { name: 'units', pk: '/runId' }
  { name: 'drives', pk: '/id' }
  { name: 'plans', pk: '/runId' }
  { name: 'auditlog', pk: '/runId' }
  { name: 'jobs', pk: '/id' }
  { name: 'targets', pk: '/module' }
]
var storageName = empty(storageAccountName) ? take(toLower('${baseName}lake${uniqueString(resourceGroup().id)}'), 24) : storageAccountName
var cosmosName = empty(cosmosAccountName) ? toLower('${baseName}-cosmos-${uniqueString(resourceGroup().id)}') : cosmosAccountName
var duckdbMemoryLimit = planSku == 'P0v3' ? '1GB' : '2GB'

// Tags per resource type: tags, then that type's entry in tagsByResource. Sub-resources (Cosmos
// databases and containers, lake containers, the log table) and role assignments carry none,
// the same as infra/scripts/setup (Add-SetupTags in common.ps1).
var workspaceTags = union(tags, tagsByResource[?'Microsoft.OperationalInsights/workspaces'] ?? {})
var appInsightsTags = union(tags, tagsByResource[?'Microsoft.Insights/components'] ?? {})
var dceTags = union(tags, tagsByResource[?'Microsoft.Insights/dataCollectionEndpoints'] ?? {})
var dcrTags = union(tags, tagsByResource[?'Microsoft.Insights/dataCollectionRules'] ?? {})
var storageTags = union(tags, tagsByResource[?'Microsoft.Storage/storageAccounts'] ?? {})
var cosmosTags = union(tags, tagsByResource[?'Microsoft.DocumentDB/databaseAccounts'] ?? {})
var planTags = union(tags, tagsByResource[?'Microsoft.Web/serverfarms'] ?? {})
var siteTags = union(tags, tagsByResource[?'Microsoft.Web/sites'] ?? {})
var groupTags = union(tags, tagsByResource[?'Microsoft.Resources/resourceGroups'] ?? {})

// The resource group: its own tags are kept and these added (or changed), the way the scripts'
// step 2 does it. Skipped when there is nothing to add.
resource groupTagging 'Microsoft.Resources/tags@2024-03-01' = if (!empty(groupTags)) {
  name: 'default'
  properties: { tags: union(resourceGroup().?tags ?? {}, groupTags) }
}

// ---------------------------------------------------------------------------
// Step 5: monitoring
// ---------------------------------------------------------------------------
resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${baseName}-law'
  location: location
  tags: workspaceTags
  properties: { sku: { name: 'PerGB2018' }, retentionInDays: 30 }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: '${baseName}-ai'
  location: location
  tags: appInsightsTags
  kind: 'web'
  properties: { Application_Type: 'web', WorkspaceResourceId: logAnalytics.id }
}

// The server's own log lines go through the Logs Ingestion API
// (src/utils/azuremonitortransport.ts): custom table <- data collection rule <- endpoint.
// Same names and columns as infra/scripts/setup/05-monitoring.ps1.
var logTableName = 'SurgeRunnerLogs_CL'
var logStreamName = 'Custom-${logTableName}'
var logColumns = [
  { name: 'TimeGenerated', type: 'datetime' }
  { name: 'Level', type: 'string' }
  { name: 'Message', type: 'string' }
  { name: 'Source', type: 'string' }
  { name: 'Service', type: 'string' }
  { name: 'Instance', type: 'string' }
  { name: 'Environment', type: 'string' }
  { name: 'Properties', type: 'string' }
]

resource logTable 'Microsoft.OperationalInsights/workspaces/tables@2022-10-01' = {
  parent: logAnalytics
  name: logTableName
  properties: {
    schema: { name: logTableName, columns: logColumns }
    retentionInDays: 30
  }
}

resource logsDce 'Microsoft.Insights/dataCollectionEndpoints@2023-03-11' = {
  name: '${baseName}-dce'
  location: location
  tags: dceTags
  properties: { networkAcls: { publicNetworkAccess: 'Enabled' } }
}

resource logsDcr 'Microsoft.Insights/dataCollectionRules@2023-03-11' = {
  name: '${baseName}-logs-dcr'
  location: location
  tags: dcrTags
  properties: {
    dataCollectionEndpointId: logsDce.id
    streamDeclarations: { '${logStreamName}': { columns: logColumns } }
    destinations: { logAnalytics: [{ workspaceResourceId: logAnalytics.id, name: 'law' }] }
    dataFlows: [{ streams: [logStreamName], destinations: ['law'], transformKql: 'source', outputStream: logStreamName }]
  }
  dependsOn: [logTable]
}

// ---------------------------------------------------------------------------
// Step 3: the data lake (ADLS Gen2)
// ---------------------------------------------------------------------------
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  tags: storageTags
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    isHnsEnabled: true
    minimumTlsVersion: 'TLS1_2'
    allowBlobPublicAccess: false
    supportsHttpsTrafficOnly: true
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
}

resource lakeContainers 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = [for zone in lakeZones: {
  parent: blobService
  name: zone
}]

// ---------------------------------------------------------------------------
// Step 4: Cosmos DB serverless, one database per site, eight containers each
// ---------------------------------------------------------------------------
resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2024-05-15' = {
  name: cosmosName
  location: location
  tags: cosmosTags
  kind: 'GlobalDocumentDB'
  properties: {
    databaseAccountOfferType: 'Standard'
    locations: [{ locationName: location, failoverPriority: 0 }]
    capabilities: [{ name: 'EnableServerless' }]
    consistencyPolicy: { defaultConsistencyLevel: 'Session' }
    disableLocalAuth: false // developers may use the key against the dev database
    minimalTlsVersion: 'Tls12'
  }
}

resource cosmosDbs 'Microsoft.DocumentDB/databaseAccounts/sqlDatabases@2024-05-15' = [for db in cosmosDatabases: {
  parent: cosmos
  name: db
  properties: { resource: { id: db } }
}]

@batchSize(1)
resource cosmosContainerResources 'Microsoft.DocumentDB/databaseAccounts/sqlDatabases/containers@2024-05-15' = [for i in range(0, length(cosmosDatabases) * length(cosmosContainers)): {
  parent: cosmosDbs[i / length(cosmosContainers)]
  name: cosmosContainers[i % length(cosmosContainers)].name
  properties: {
    resource: {
      id: cosmosContainers[i % length(cosmosContainers)].name
      partitionKey: { paths: [cosmosContainers[i % length(cosmosContainers)].pk], kind: 'Hash' }
    }
  }
}]

// ---------------------------------------------------------------------------
// Steps 6 and 7: App Service plan, web app, slots, settings
// ---------------------------------------------------------------------------
resource plan 'Microsoft.Web/serverfarms@2023-12-01' = {
  name: planName
  location: location
  tags: planTags
  kind: 'linux'
  sku: { name: planSku, tier: 'PremiumV3' }
  properties: { reserved: true }
}

// Same as infra/appsettings/*.json minus the four slot settings and GRAPH_AUTH_TYPE (per site, below).
var commonAppSettings = [
  { name: 'WEBSITE_RUN_FROM_PACKAGE', value: '1' }
  { name: 'SCM_DO_BUILD_DURING_DEPLOYMENT', value: 'false' }
  { name: 'NODE_ENV', value: 'production' }
  { name: 'LOG_LEVEL', value: 'info' }
  { name: 'CLIENT_ID', value: clientId }
  { name: 'TENANT_ID', value: tenantId }
  { name: 'ADMIN_GROUP_ID', value: adminGroupId }
  { name: 'AZURE_COSMOS_ENDPOINT', value: cosmos.properties.documentEndpoint }
  { name: 'AZURE_COSMOS_AUTH_TYPE', value: 'managedSystemIdentity' }
  { name: 'LAKE_ACCOUNT_URL', value: storage.properties.primaryEndpoints.dfs }
  { name: 'JOB_TIMEZONE', value: jobTimezone }
  { name: 'PRINCIPAL_ACCESS_RESOLVE_APPS', value: resolveAppPrincipals ? 'true' : 'false' }
  { name: 'DUCKDB_MEMORY_LIMIT', value: duckdbMemoryLimit }
  { name: 'DUCKDB_THREADS', value: '2' }
  { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', value: appInsights.properties.ConnectionString }
  { name: 'ApplicationInsightsAgent_EXTENSION_VERSION', value: '~3' }
  { name: 'AZURE_MONITOR_LOGGING_ENABLED', value: 'true' }
  { name: 'AZURE_MONITOR_DCE_ENDPOINT', value: logsDce.properties.logsIngestion.endpoint }
  { name: 'AZURE_MONITOR_DCR_RULE_ID', value: logsDcr.properties.immutableId }
  { name: 'AZURE_MONITOR_STREAM_NAME', value: logStreamName }
  { name: 'WEBSITE_HEALTHCHECK_MAXPINGFAILURES', value: '5' }
]

var siteConfigCommon = {
  linuxFxVersion: nodeVersion
  alwaysOn: true
  http20Enabled: true
  minTlsVersion: '1.2'
  ftpsState: 'Disabled'
  healthCheckPath: '/server/ready'
  appCommandLine: 'npm start'
}

// Graph sign-in per site. A site in appRegistrationSites keeps the four GRAPH_* settings it has
// now (read from the site before it is updated; ARM evaluates only the branch of if() it takes,
// so nothing is read for a managed-identity site or on a first deployment). Without this, the
// appSettings list below, which replaces every setting on the site, would switch it back.
var graphManagedIdentity = [{ name: 'GRAPH_AUTH_TYPE', value: 'managedSystemIdentity' }]
var graphSettingNames = ['GRAPH_AUTH_TYPE', 'GRAPH_CLIENT_ID', 'GRAPH_CLIENT_CERTIFICATE', 'GRAPH_CLIENT_SECRET']

resource currentWeb 'Microsoft.Web/sites@2023-12-01' existing = {
  name: webAppName
}

resource currentWebSettings 'Microsoft.Web/sites/config@2023-12-01' existing = {
  parent: currentWeb
  name: 'appsettings'
}

resource currentSlots 'Microsoft.Web/sites/slots@2023-12-01' existing = [for slot in slots: {
  parent: currentWeb
  name: slot
}]

resource currentSlotSettings 'Microsoft.Web/sites/slots/config@2023-12-01' existing = [for i in range(0, length(slots)): {
  parent: currentSlots[i]
  name: 'appsettings'
}]

resource web 'Microsoft.Web/sites@2023-12-01' = {
  name: webAppName
  location: location
  tags: siteTags
  kind: 'app,linux'
  identity: { type: 'SystemAssigned' }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    siteConfig: union(siteConfigCommon, {
      appSettings: concat(commonAppSettings, contains(appRegistrationSites, 'prod') ? [
        { name: 'GRAPH_AUTH_TYPE', value: currentWebSettings.list().properties.?GRAPH_AUTH_TYPE ?? 'managedSystemIdentity' }
        { name: 'GRAPH_CLIENT_ID', value: currentWebSettings.list().properties.?GRAPH_CLIENT_ID ?? '' }
        { name: 'GRAPH_CLIENT_CERTIFICATE', value: currentWebSettings.list().properties.?GRAPH_CLIENT_CERTIFICATE ?? '' }
        { name: 'GRAPH_CLIENT_SECRET', value: currentWebSettings.list().properties.?GRAPH_CLIENT_SECRET ?? '' }
      ] : graphManagedIdentity, [
        { name: 'APP_ROLE', value: 'core' }
        { name: 'JOBS_ENABLED', value: 'true' }
        { name: 'AZURE_COSMOS_DB', value: '${baseName}-prod' }
        { name: 'LAKE_PREFIX', value: 'prod' }
      ])
    })
  }
}

// The four slot settings never move on swap, and neither does a site's Graph sign-in
// (graph-app-registration.ps1 marks the GRAPH_* settings as slot settings too).
resource stickySettings 'Microsoft.Web/sites/config@2023-12-01' = {
  parent: web
  name: 'slotConfigNames'
  properties: { appSettingNames: concat(['APP_ROLE', 'JOBS_ENABLED', 'AZURE_COSMOS_DB', 'LAKE_PREFIX'], graphSettingNames) }
}

// Basic auth publishing off: the workflows deploy with OIDC.
resource webFtpPolicy 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2023-12-01' = {
  parent: web
  name: 'ftp'
  properties: { allow: false }
}

resource webScmPolicy 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2023-12-01' = {
  parent: web
  name: 'scm'
  properties: { allow: false }
}

resource webSlots 'Microsoft.Web/sites/slots@2023-12-01' = [for (slot, i) in slots: {
  parent: web
  name: slot
  location: location
  tags: siteTags
  kind: 'app,linux'
  identity: { type: 'SystemAssigned' }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    siteConfig: union(siteConfigCommon, {
      appSettings: concat(commonAppSettings, contains(appRegistrationSites, slot) ? [
        { name: 'GRAPH_AUTH_TYPE', value: currentSlotSettings[i].list().properties.?GRAPH_AUTH_TYPE ?? 'managedSystemIdentity' }
        { name: 'GRAPH_CLIENT_ID', value: currentSlotSettings[i].list().properties.?GRAPH_CLIENT_ID ?? '' }
        { name: 'GRAPH_CLIENT_CERTIFICATE', value: currentSlotSettings[i].list().properties.?GRAPH_CLIENT_CERTIFICATE ?? '' }
        { name: 'GRAPH_CLIENT_SECRET', value: currentSlotSettings[i].list().properties.?GRAPH_CLIENT_SECRET ?? '' }
      ] : graphManagedIdentity, [
        { name: 'APP_ROLE', value: 'core' }
        // Staging must not run jobs while it waits to be swapped into production.
        { name: 'JOBS_ENABLED', value: slot == 'dev' ? 'true' : 'false' }
        { name: 'AZURE_COSMOS_DB', value: '${baseName}-${slot}' }
        { name: 'LAKE_PREFIX', value: slot }
      ])
    })
  }
}]

// App Service logs → Application logging: File System on each site, so Monitoring → Log stream
// shows the container's console output (on Linux it shows nothing without it). 35 MB, 7 days.
var containerLogs = { httpLogs: { fileSystem: { enabled: true, retentionInMb: 35, retentionInDays: 7 } } }

resource webLogs 'Microsoft.Web/sites/config@2023-12-01' = {
  parent: web
  name: 'logs'
  properties: containerLogs
}

resource slotLogs 'Microsoft.Web/sites/slots/config@2023-12-01' = [for i in range(0, length(slots)): {
  parent: webSlots[i]
  name: 'logs'
  properties: containerLogs
}]

resource slotFtpPolicy 'Microsoft.Web/sites/slots/basicPublishingCredentialsPolicies@2023-12-01' = [for i in range(0, length(slots)): {
  parent: webSlots[i]
  name: 'ftp'
  properties: { allow: false }
}]

resource slotScmPolicy 'Microsoft.Web/sites/slots/basicPublishingCredentialsPolicies@2023-12-01' = [for i in range(0, length(slots)): {
  parent: webSlots[i]
  name: 'scm'
  properties: { allow: false }
}]

// ---------------------------------------------------------------------------
// Step 8: role assignments for the three system-assigned identities
// ---------------------------------------------------------------------------
var storageBlobDataContributor = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
var cosmosDataContributor = '${cosmos.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002'

resource lakeRoleWeb 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(storage.id, web.name, 'lake')
  scope: storage
  properties: { roleDefinitionId: storageBlobDataContributor, principalId: web.identity.principalId, principalType: 'ServicePrincipal' }
}

resource lakeRoleSlots 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for i in range(0, length(slots)): {
  name: guid(storage.id, web.name, slots[i], 'lake')
  scope: storage
  properties: { roleDefinitionId: storageBlobDataContributor, principalId: webSlots[i].identity.principalId, principalType: 'ServicePrincipal' }
}]

resource cosmosRoleWeb 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2024-05-15' = {
  parent: cosmos
  name: guid(cosmos.id, web.name, 'data')
  properties: { roleDefinitionId: cosmosDataContributor, principalId: web.identity.principalId, scope: cosmos.id }
}

@batchSize(1)
resource cosmosRoleSlots 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2024-05-15' = [for i in range(0, length(slots)): {
  parent: cosmos
  name: guid(cosmos.id, web.name, slots[i], 'data')
  properties: { roleDefinitionId: cosmosDataContributor, principalId: webSlots[i].identity.principalId, scope: cosmos.id }
  dependsOn: [cosmosRoleWeb]
}]

// Monitoring Metrics Publisher on the log rule: lets each identity send log lines through it.
var monitoringMetricsPublisher = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '3913510d-42f4-4e42-8a64-420c390055eb')

resource logsRoleWeb 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(logsDcr.id, web.name, 'logs')
  scope: logsDcr
  properties: { roleDefinitionId: monitoringMetricsPublisher, principalId: web.identity.principalId, principalType: 'ServicePrincipal' }
}

resource logsRoleSlots 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for i in range(0, length(slots)): {
  name: guid(logsDcr.id, web.name, slots[i], 'logs')
  scope: logsDcr
  properties: { roleDefinitionId: monitoringMetricsPublisher, principalId: webSlots[i].identity.principalId, principalType: 'ServicePrincipal' }
}]

// ---------------------------------------------------------------------------
// Outputs: the worksheet values the remaining steps need
// ---------------------------------------------------------------------------
output webAppName string = web.name
output prodHost string = web.properties.defaultHostName
output devHost string = webSlots[0].properties.defaultHostName
output stagingHost string = webSlots[1].properties.defaultHostName
output prodPrincipalId string = web.identity.principalId
output devPrincipalId string = webSlots[0].identity.principalId
output stagingPrincipalId string = webSlots[1].identity.principalId
output cosmosAccount string = cosmos.name
output cosmosEndpoint string = cosmos.properties.documentEndpoint
output lakeDfsUrl string = storage.properties.primaryEndpoints.dfs
output appInsightsConnectionString string = appInsights.properties.ConnectionString
output adminGroupId string = adminGroupId
output tenantId string = tenantId
output subscriptionId string = subscription().subscriptionId
var step3Repository = empty(githubRepository) ? '<owner>/<repo>' : githubRepository
var step3DeployIdentity = codeDelivery == 'github' ? 'githubRepository=${step3Repository}' : 'createGitHubDeployIdentity=false'

@description('Run this in Azure Cloud Shell as a Global Administrator to grant the Graph roles and (codeDelivery github) create the GitHub deployment identity.')
output step3Command string = 'az deployment group create -g ${resourceGroup().name} -n surgerunner-entra --template-uri ${deployRepoBaseUrl}/entraTemplate.json -p webAppName=${web.name} prodPrincipalId=${web.identity.principalId} devPrincipalId=${webSlots[0].identity.principalId} stagingPrincipalId=${webSlots[1].identity.principalId} ${step3DeployIdentity}'

@description('codeDelivery package: run this in Azure Cloud Shell (Owner or Website Contributor on the web app) with the package link you were given, to install or update SurgeRunner. The link is read once; the web app keeps its own copy.')
output deployPackageCommand string = codeDelivery == 'package' ? 'az webapp deploy -g ${resourceGroup().name} -n ${web.name} --type zip --src-url "<package link>"' : ''
