// ============================================================================
// Azure Private Storage with SAS Access POC
// Self-contained deployment in Canada Central
// Uses Azure Verified Modules (AVM) from the Bicep Public Registry
// Address space: 10.1.0.0/16 (compatible for future peering with hub 10.0.0.0/16)
// ============================================================================

targetScope = 'resourceGroup'

// ============================================================================
// Parameters
// ============================================================================

@description('Azure region for all resources')
param location string = 'canadacentral'

@description('Environment name')
param environmentName string = 'poc'

@description('Custom domain for Application Gateway')
param customDomainName string = 'storage-poc.cmw-ms.com'

@description('Virtual network address space (non-overlapping with hub 10.0.0.0/16)')
param vnetAddressPrefix string = '10.1.0.0/16'

@description('Object ID of the user/principal deploying this template (for Key Vault certificate management)')
param deployerPrincipalId string = ''

@description('Name of the SSL certificate in Key Vault (leave empty to skip HTTPS configuration)')
param sslCertificateName string = ''

@description('Base64-encoded PFX certificate (generate with: [Convert]::ToBase64String([IO.File]::ReadAllBytes("cert.pfx")))')
@secure()
param sslCertificatePfxBase64 string = ''

@description('Password for the PFX certificate')
@secure()
param sslCertificatePassword string = ''

@description('Deployer IP address for Key Vault access when locked down (get with: Invoke-RestMethod ipify.org)')
param deployerIpAddress string = ''

@description('Lock down Key Vault network access (default true for production)')
param lockDownKeyVault bool = true

@description('Tags to apply to all resources')
param tags object = {
  Environment: environmentName
  Project: 'PrivateStorageSAS'
  ManagedBy: 'Bicep'
}

// ============================================================================
// Variables
// ============================================================================

// Resource names (fixed for POC)
var vnetName = 'vnet-stgpoc-cc'
var storageAccountName = 'stcmwstgpoc'
var keyVaultName = 'kv-cmwstgpoc'
var appServicePlanName = 'asp-cmwstgpoc'
var appServiceName = 'app-cmwstgpoc'
var appGatewayName = 'agw-cmwstgpoc'
var publicIpName = 'pip-agw-cmwstgpoc'
var managedIdentityName = 'id-cmwstgpoc'
var logAnalyticsName = 'log-cmwstgpoc'
var appInsightsName = 'appi-cmwstgpoc'

// App Service Resource Provider principal ID (Microsoft Azure App Service)
// This is a well-known ID but the object ID varies by tenant
var appServiceRPPrincipalId = 'fd4afe00-f7d0-4f8b-809f-8767c14805cd'

// Subnet configurations
var subnets = [
  {
    name: 'AppGatewaySubnet'
    addressPrefix: '10.1.1.0/24'
  }
  {
    name: 'snet-services'
    addressPrefix: '10.1.2.0/24'
  }
  {
    name: 'snet-appservice'
    addressPrefix: '10.1.3.0/24'
  }
]

// ============================================================================
// Network Security Group for App Gateway Subnet
// ============================================================================

@description('NSG for Application Gateway subnet with required rules')
module nsgAppGateway 'br/public:avm/res/network/network-security-group:0.5.0' = {
  name: 'nsg-appgw-deployment'
  params: {
    name: 'nsg-appgw'
    location: location
    tags: tags
    securityRules: [
      {
        name: 'AllowHTTP'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'Internet'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '80'
        }
      }
      {
        name: 'AllowHTTPS'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'Internet'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '443'
        }
      }
      {
        name: 'AllowGatewayManager'
        properties: {
          priority: 2702
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: 'GatewayManager'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '65200-65535'
        }
      }
    ]
  }
}

// ============================================================================
// Virtual Network (using AVM)
// ============================================================================

@description('Virtual Network with subnets')
module virtualNetwork 'br/public:avm/res/network/virtual-network:0.5.2' = {
  name: 'vnet-deployment'
  dependsOn: [nsgAppGateway]
  params: {
    name: vnetName
    location: location
    tags: tags
    addressPrefixes: [vnetAddressPrefix]
    subnets: [
      {
        name: subnets[0].name // AppGatewaySubnet
        addressPrefix: subnets[0].addressPrefix
        networkSecurityGroupResourceId: nsgAppGateway.outputs.resourceId
      }
      {
        name: subnets[1].name // snet-services (Private Endpoints)
        addressPrefix: subnets[1].addressPrefix
        privateEndpointNetworkPolicies: 'Disabled'
      }
      {
        name: subnets[2].name // snet-appservice (VNet Integration)
        addressPrefix: subnets[2].addressPrefix
        delegation: 'Microsoft.Web/serverFarms'
      }
    ]
  }
}

// ============================================================================
// Private DNS Zones
// ============================================================================

@description('Private DNS Zone for Storage Blob')
resource privateDnsZoneBlob 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: 'privatelink.blob.${az.environment().suffixes.storage}'
  location: 'global'
  tags: tags
}

@description('Private DNS Zone for Key Vault')
resource privateDnsZoneKeyVault 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: 'privatelink.vaultcore.azure.net'
  location: 'global'
  tags: tags
}

@description('Private DNS Zone for App Service')
resource privateDnsZoneWebsites 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: 'privatelink.azurewebsites.net'
  location: 'global'
  tags: tags
}

// Link DNS Zones to VNet
resource privateDnsZoneLinkBlob 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = {
  parent: privateDnsZoneBlob
  name: 'link-${vnetName}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: virtualNetwork.outputs.resourceId }
  }
}

resource privateDnsZoneLinkKeyVault 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = {
  parent: privateDnsZoneKeyVault
  name: 'link-${vnetName}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: virtualNetwork.outputs.resourceId }
  }
}

resource privateDnsZoneLinkWebsites 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = {
  parent: privateDnsZoneWebsites
  name: 'link-${vnetName}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: virtualNetwork.outputs.resourceId }
  }
}

// ============================================================================
// User-Assigned Managed Identity
// ============================================================================

@description('User-assigned Managed Identity for App Service and App Gateway')
resource managedIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: managedIdentityName
  location: location
  tags: tags
}

// ============================================================================
// Log Analytics Workspace
// ============================================================================

@description('Log Analytics Workspace for centralized logging and diagnostics')
resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: logAnalyticsName
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

// ============================================================================
// Application Insights
// ============================================================================

@description('Application Insights for App Service monitoring')
resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: appInsightsName
  location: location
  tags: tags
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalytics.id
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
  }
}

// ============================================================================
// Key Vault (using AVM)
// ============================================================================

@description('Key Vault for storing SSL certificates')
module keyVault 'br/public:avm/res/key-vault/vault:0.11.2' = {
  name: 'keyvault-deployment'
  dependsOn: [
    virtualNetwork
    privateDnsZoneLinkKeyVault
  ]
  params: {
    name: keyVaultName
    location: location
    tags: tags
    enableRbacAuthorization: true
    enablePurgeProtection: false
    enableSoftDelete: false
    sku: 'standard'
    // Key Vault network access control
    // Set lockDownKeyVault=false for initial deployment to allow certificate import
    networkAcls: {
      bypass: 'AzureServices'
      defaultAction: lockDownKeyVault ? 'Deny' : 'Allow'
      ipRules: lockDownKeyVault && !empty(deployerIpAddress) ? [
        {
          value: deployerIpAddress
        }
      ] : []
    }
    privateEndpoints: [
      {
        name: 'pe-${keyVaultName}'
        subnetResourceId: virtualNetwork.outputs.subnetResourceIds[1] // snet-services
        privateDnsZoneGroup: {
          name: 'default'
          privateDnsZoneGroupConfigs: [
            {
              name: 'config1'
              privateDnsZoneResourceId: privateDnsZoneKeyVault.id
            }
          ]
        }
      }
    ]
    roleAssignments: union([
      {
        principalId: managedIdentity.properties.principalId
        roleDefinitionIdOrName: 'Key Vault Secrets User'
        principalType: 'ServicePrincipal'
      }
      {
        principalId: managedIdentity.properties.principalId
        roleDefinitionIdOrName: 'Key Vault Certificate User'
        principalType: 'ServicePrincipal'
      }
      {
        // App Service Resource Provider needs access to import certificates
        principalId: appServiceRPPrincipalId
        roleDefinitionIdOrName: 'Key Vault Secrets User'
        principalType: 'ServicePrincipal'
      }
    ], !empty(deployerPrincipalId) ? [
      {
        principalId: deployerPrincipalId
        roleDefinitionIdOrName: 'Key Vault Certificates Officer'
        principalType: 'User'
      }
    ] : [])
  }
}

// ============================================================================
// Import SSL Certificate to Key Vault
// ============================================================================

@description('Import SSL certificate to Key Vault from base64 PFX')
resource sslCertificateImport 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (!empty(sslCertificateName) && !empty(sslCertificatePfxBase64)) {
  name: '${keyVaultName}/${sslCertificateName}'
  dependsOn: [keyVault]
  properties: {
    value: sslCertificatePfxBase64
    contentType: 'application/x-pkcs12'
    attributes: {
      enabled: true
    }
  }
}

// ============================================================================
// Storage Account (using AVM)
// ============================================================================

@description('Storage Account with private endpoint - no public access')
module storageAccount 'br/public:avm/res/storage/storage-account:0.15.0' = {
  name: 'storage-deployment'
  dependsOn: [
    virtualNetwork
    privateDnsZoneLinkBlob
  ]
  params: {
    name: storageAccountName
    location: location
    tags: tags
    skuName: 'Standard_LRS'
    kind: 'StorageV2'
    accessTier: 'Hot'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false // Using Managed Identity + RBAC only (User Delegation SAS)
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      bypass: 'AzureServices'
      defaultAction: 'Deny'
    }
    privateEndpoints: [
      {
        name: 'pe-${storageAccountName}-blob'
        service: 'blob'
        subnetResourceId: virtualNetwork.outputs.subnetResourceIds[1] // snet-services
        privateDnsZoneGroup: {
          name: 'default'
          privateDnsZoneGroupConfigs: [
            {
              name: 'config1'
              privateDnsZoneResourceId: privateDnsZoneBlob.id
            }
          ]
        }
      }
    ]
    blobServices: {
      containerDeleteRetentionPolicyEnabled: false
      deleteRetentionPolicyEnabled: false
      containers: [
        {
          name: 'images'
          publicAccess: 'None'
        }
      ]
    }
    roleAssignments: [
      {
        principalId: managedIdentity.properties.principalId
        roleDefinitionIdOrName: 'Storage Blob Data Contributor'
        principalType: 'ServicePrincipal'
      }
      {
        principalId: managedIdentity.properties.principalId
        roleDefinitionIdOrName: 'Storage Blob Delegator'
        principalType: 'ServicePrincipal'
      }
    ]
  }
}

// ============================================================================
// App Service Plan
// ============================================================================

@description('App Service Plan (B1 - minimum for VNet integration)')
resource appServicePlan 'Microsoft.Web/serverfarms@2023-12-01' = {
  name: appServicePlanName
  location: location
  tags: tags
  sku: {
    name: 'B1'
    tier: 'Basic'
    capacity: 1
  }
  kind: 'linux'
  properties: {
    reserved: true // Required for Linux
  }
}

// ============================================================================
// App Service (Python/Streamlit)
// ============================================================================

@description('App Service for Streamlit application')
resource appService 'Microsoft.Web/sites@2023-12-01' = {
  name: appServiceName
  location: location
  tags: union(tags, { 'azd-service-name': 'web' })
  dependsOn: [
    virtualNetwork
  ]
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${managedIdentity.id}': {}
    }
  }
  properties: {
    serverFarmId: appServicePlan.id
    httpsOnly: true
    publicNetworkAccess: 'Enabled' // Must be Enabled for SCM deployment; main site protected by IP restrictions
    virtualNetworkSubnetId: virtualNetwork.outputs.subnetResourceIds[2] // snet-appservice
    vnetRouteAllEnabled: true
    siteConfig: {
      linuxFxVersion: 'PYTHON|3.11'
      alwaysOn: false // B1 doesn't support Always On
      ftpsState: 'Disabled'
      webSocketsEnabled: true // Required for Streamlit real-time updates
      appCommandLine: 'python -m pip install -r requirements.txt && python -m streamlit run app.py --server.port 8000 --server.address 0.0.0.0 --server.headless true --server.enableCORS false --server.enableXsrfProtection false'
      appSettings: [
        {
          name: 'STORAGE_ACCOUNT_NAME'
          value: storageAccountName
        }
        {
          name: 'STORAGE_CONTAINER_NAME'
          value: 'images'
        }
        {
          name: 'CUSTOM_DOMAIN'
          value: customDomainName
        }
        {
          name: 'AZURE_CLIENT_ID'
          value: managedIdentity.properties.clientId
        }
        {
          name: 'SCM_DO_BUILD_DURING_DEPLOYMENT'
          value: 'true'
        }
        {
          name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
          value: appInsights.properties.ConnectionString
        }
        {
          name: 'ApplicationInsightsAgent_EXTENSION_VERSION'
          value: '~3'
        }
      ]
      // Main site: Allow only from App Gateway subnet (private endpoint traffic)
      ipSecurityRestrictions: [
        {
          name: 'AllowAppGatewaySubnet'
          description: 'Allow traffic from Application Gateway subnet'
          action: 'Allow'
          priority: 100
          vnetSubnetResourceId: virtualNetwork.outputs.subnetResourceIds[0] // AppGatewaySubnet
        }
        {
          name: 'DenyAll'
          description: 'Deny all other traffic'
          action: 'Deny'
          priority: 2147483647
          ipAddress: 'Any'
        }
      ]
      // SCM site: Allow deployer IP for azd deploy
      scmIpSecurityRestrictions: !empty(deployerIpAddress) ? [
        {
          name: 'AllowDeployerIP'
          description: 'Allow deployment from deployer IP'
          action: 'Allow'
          priority: 100
          ipAddress: '${deployerIpAddress}/32'
        }
        {
          name: 'DenyAll'
          description: 'Deny all other SCM traffic'
          action: 'Deny'
          priority: 2147483647
          ipAddress: 'Any'
        }
      ] : []
      scmIpSecurityRestrictionsUseMain: false // SCM site has its own rules
    }
  }
}

// ============================================================================
// App Service Certificate from Key Vault
// ============================================================================

@description('App Service Certificate imported from Key Vault')
resource appServiceCertificate 'Microsoft.Web/certificates@2023-12-01' = if (!empty(sslCertificateName)) {
  name: 'cert-${appServiceName}'
  location: location
  tags: tags
  properties: {
    keyVaultId: keyVault.outputs.resourceId
    keyVaultSecretName: sslCertificateName
    serverFarmId: appServicePlan.id
  }
}

// ============================================================================
// Custom Domain Hostname Binding with SSL
// ============================================================================

@description('Custom domain hostname binding for App Service')
resource appServiceHostnameBinding 'Microsoft.Web/sites/hostNameBindings@2023-12-01' = if (!empty(sslCertificateName)) {
  parent: appService
  name: customDomainName
  properties: {
    siteName: appServiceName
    hostNameType: 'Verified'
    sslState: 'SniEnabled'
    thumbprint: !empty(sslCertificateName) ? appServiceCertificate.properties.thumbprint : ''
  }
}

// ============================================================================
// App Service Private Endpoint
// ============================================================================

@description('Private Endpoint for App Service')
resource appServicePrivateEndpoint 'Microsoft.Network/privateEndpoints@2024-05-01' = {
  name: 'pe-${appServiceName}'
  location: location
  tags: tags
  properties: {
    subnet: {
      id: virtualNetwork.outputs.subnetResourceIds[1] // snet-services
    }
    privateLinkServiceConnections: [
      {
        name: 'pe-${appServiceName}'
        properties: {
          privateLinkServiceId: appService.id
          groupIds: ['sites']
        }
      }
    ]
  }
}

@description('Private DNS Zone Group for App Service')
resource appServiceDnsZoneGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = {
  parent: appServicePrivateEndpoint
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [
      {
        name: 'config1'
        properties: {
          privateDnsZoneId: privateDnsZoneWebsites.id
        }
      }
    ]
  }
}

// ============================================================================
// Public IP for Application Gateway
// ============================================================================

@description('Public IP for Application Gateway')
resource publicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: publicIpName
  location: location
  tags: tags
  sku: {
    name: 'Standard'
    tier: 'Regional'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
  }
}

// ============================================================================
// Application Gateway (using AVM)
// ============================================================================

@description('Application Gateway for public ingress with path-based routing')
module applicationGateway 'br/public:avm/res/network/application-gateway:0.6.0' = {
  name: 'appgw-deployment'
  params: {
    name: appGatewayName
    location: location
    tags: tags
    sku: 'Standard_v2'
    zones: [] // No zone redundancy for POC
    managedIdentities: {
      userAssignedResourceIds: [managedIdentity.id]
    }
    gatewayIPConfigurations: [
      {
        name: 'appGatewayIpConfig'
        properties: {
          subnet: {
            id: virtualNetwork.outputs.subnetResourceIds[0] // AppGatewaySubnet
          }
        }
      }
    ]
    frontendIPConfigurations: [
      {
        name: 'appGwPublicFrontendIp'
        properties: {
          publicIPAddress: {
            id: publicIp.id
          }
        }
      }
    ]
    frontendPorts: [
      {
        name: 'port_80'
        properties: {
          port: 80
        }
      }
      {
        name: 'port_443'
        properties: {
          port: 443
        }
      }
    ]
    backendAddressPools: [
      {
        name: 'appServiceBackendPool'
        properties: {
          backendAddresses: [
            {
              fqdn: appService.properties.defaultHostName // Use azurewebsites.net FQDN - private endpoint presents this cert
            }
          ]
        }
      }
      {
        name: 'storageBackendPool'
        properties: {
          backendAddresses: [
            {
              fqdn: '${storageAccountName}.blob.${az.environment().suffixes.storage}'
            }
          ]
        }
      }
    ]
    backendHttpSettingsCollection: [
      {
        name: 'appServiceHttpSettings'
        properties: {
          port: 443
          protocol: 'Https'
          cookieBasedAffinity: 'Disabled'
          pickHostNameFromBackendAddress: true // Use backend FQDN as Host header - required for private endpoint SSL
          requestTimeout: 180 // Increased for WebSocket connections (Streamlit)
          probe: {
            id: resourceId('Microsoft.Network/applicationGateways/probes', appGatewayName, 'appServiceHealthProbe')
          }
        }
      }
      {
        name: 'storageHttpSettings'
        properties: {
          port: 443
          protocol: 'Https'
          cookieBasedAffinity: 'Disabled'
          pickHostNameFromBackendAddress: true
          requestTimeout: 30
          probe: {
            id: resourceId('Microsoft.Network/applicationGateways/probes', appGatewayName, 'storageHealthProbe')
          }
        }
      }
    ]
    httpListeners: [
      {
        name: 'httpListener'
        properties: {
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/applicationGateways/frontendIPConfigurations', appGatewayName, 'appGwPublicFrontendIp')
          }
          frontendPort: {
            id: resourceId('Microsoft.Network/applicationGateways/frontendPorts', appGatewayName, 'port_80')
          }
          protocol: 'Http'
          hostName: customDomainName
        }
      }
      {
        name: 'httpsListener'
        properties: {
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/applicationGateways/frontendIPConfigurations', appGatewayName, 'appGwPublicFrontendIp')
          }
          frontendPort: {
            id: resourceId('Microsoft.Network/applicationGateways/frontendPorts', appGatewayName, 'port_443')
          }
          protocol: 'Https'
          hostName: customDomainName
          sslCertificate: !empty(sslCertificateName) ? {
            id: resourceId('Microsoft.Network/applicationGateways/sslCertificates', appGatewayName, 'ssl-${customDomainName}')
          } : null
          requireServerNameIndication: true
        }
      }
    ]
    sslCertificates: !empty(sslCertificateName) ? [
      {
        // Note: Use RSA certificates, not ECDSA - App Gateway v2 has issues with ECDSA certs
        // Certificate must be uploaded to Key Vault before deployment
        name: 'ssl-${customDomainName}'
        properties: {
          keyVaultSecretId: '${keyVault.outputs.uri}secrets/${sslCertificateName}'
        }
      }
    ] : []
    urlPathMaps: [
      {
        name: 'pathBasedRouting'
        properties: {
          defaultBackendAddressPool: {
            id: resourceId('Microsoft.Network/applicationGateways/backendAddressPools', appGatewayName, 'appServiceBackendPool')
          }
          defaultBackendHttpSettings: {
            id: resourceId('Microsoft.Network/applicationGateways/backendHttpSettingsCollection', appGatewayName, 'appServiceHttpSettings')
          }
          pathRules: [
            {
              name: 'imagesPath'
              properties: {
                paths: ['/images/*']
                backendAddressPool: {
                  id: resourceId('Microsoft.Network/applicationGateways/backendAddressPools', appGatewayName, 'storageBackendPool')
                }
                backendHttpSettings: {
                  id: resourceId('Microsoft.Network/applicationGateways/backendHttpSettingsCollection', appGatewayName, 'storageHttpSettings')
                }
              }
            }
          ]
        }
      }
    ]
    requestRoutingRules: union([
      {
        name: 'pathBasedRoutingRule'
        properties: {
          priority: 100
          ruleType: 'PathBasedRouting'
          httpListener: {
            id: resourceId('Microsoft.Network/applicationGateways/httpListeners', appGatewayName, 'httpListener')
          }
          urlPathMap: {
            id: resourceId('Microsoft.Network/applicationGateways/urlPathMaps', appGatewayName, 'pathBasedRouting')
          }
        }
      }
    ], !empty(sslCertificateName) ? [
      {
        name: 'httpsRoutingRule'
        properties: {
          priority: 90
          ruleType: 'PathBasedRouting'
          httpListener: {
            id: resourceId('Microsoft.Network/applicationGateways/httpListeners', appGatewayName, 'httpsListener')
          }
          urlPathMap: {
            id: resourceId('Microsoft.Network/applicationGateways/urlPathMaps', appGatewayName, 'pathBasedRouting')
          }
        }
      }
    ] : [])
    probes: [
      {
        name: 'appServiceHealthProbe'
        properties: {
          protocol: 'Https'
          pickHostNameFromBackendHttpSettings: true // Uses hostName from backend settings (custom domain)
          path: '/_stcore/health' // Streamlit health endpoint
          interval: 30
          timeout: 30
          unhealthyThreshold: 3
          match: {
            statusCodes: ['200-399']
          }
        }
      }
      {
        name: 'storageHealthProbe'
        properties: {
          protocol: 'Https'
          pickHostNameFromBackendHttpSettings: true
          path: '/'
          interval: 30
          timeout: 30
          unhealthyThreshold: 3
          match: {
            statusCodes: ['200-499'] // Storage returns 400 for root without SAS
          }
        }
      }
    ]
  }
}

// ============================================================================
// Diagnostic Settings
// ============================================================================

// Reference existing resources for diagnostic settings
resource appGatewayResource 'Microsoft.Network/applicationGateways@2024-05-01' existing = {
  name: appGatewayName
}

resource keyVaultResource 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: keyVaultName
}

resource storageAccountResource 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: storageAccountName
}

@description('Diagnostic settings for Application Gateway')
resource appGatewayDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'diag-${appGatewayName}'
  scope: appGatewayResource
  dependsOn: [applicationGateway]
  properties: {
    workspaceId: logAnalytics.id
    logs: [
      {
        categoryGroup: 'allLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

@description('Diagnostic settings for Key Vault')
resource keyVaultDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'diag-${keyVaultName}'
  scope: keyVaultResource
  dependsOn: [keyVault]
  properties: {
    workspaceId: logAnalytics.id
    logs: [
      {
        categoryGroup: 'allLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

@description('Diagnostic settings for Storage Account')
resource storageDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'diag-${storageAccountName}'
  scope: storageAccountResource
  dependsOn: [storageAccount]
  properties: {
    workspaceId: logAnalytics.id
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

@description('Diagnostic settings for App Service')
resource appServiceDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'diag-${appServiceName}'
  scope: appService
  properties: {
    workspaceId: logAnalytics.id
    logs: [
      {
        category: 'AppServiceHTTPLogs'
        enabled: true
      }
      {
        category: 'AppServiceConsoleLogs'
        enabled: true
      }
      {
        category: 'AppServiceAppLogs'
        enabled: true
      }
      {
        category: 'AppServicePlatformLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

// ============================================================================
// Outputs
// ============================================================================

@description('Virtual Network resource ID')
output vnetResourceId string = virtualNetwork.outputs.resourceId

@description('Virtual Network name')
output vnetName string = virtualNetwork.outputs.name

@description('Storage Account name')
output storageAccountName string = storageAccount.outputs.name

@description('Storage Account blob endpoint')
output storageBlobEndpoint string = storageAccount.outputs.primaryBlobEndpoint

@description('Key Vault name')
output keyVaultName string = keyVault.outputs.name

@description('Key Vault URI')
output keyVaultUri string = keyVault.outputs.uri

@description('App Service name')
output appServiceName string = appService.name

@description('App Service default hostname')
output appServiceHostName string = appService.properties.defaultHostName

@description('Application Gateway name')
output appGatewayName string = applicationGateway.outputs.name

@description('Application Gateway public IP address')
output appGatewayPublicIp string = publicIp.properties.ipAddress

@description('Managed Identity client ID')
output managedIdentityClientId string = managedIdentity.properties.clientId

@description('Managed Identity principal ID (for RBAC)')
output managedIdentityPrincipalId string = managedIdentity.properties.principalId

@description('Log Analytics Workspace ID')
output logAnalyticsWorkspaceId string = logAnalytics.id

@description('Application Insights connection string')
output appInsightsConnectionString string = appInsights.properties.ConnectionString

@description('Custom domain for SAS URL rewriting')
output customDomain string = customDomainName
