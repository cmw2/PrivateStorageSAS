using './main.bicep'

// ============================================================================
// Parameters for Private Storage SAS POC - Canada Central
// Self-contained deployment with new VNet (10.1.0.0/16)
// ============================================================================

param location = 'canadacentral'
param environmentName = 'poc'
param customDomainName = 'storage-poc.cmw-ms.com'

// VNet address space (non-overlapping with hub 10.0.0.0/16)
param vnetAddressPrefix = '10.1.0.0/16'

// Deployer principal ID for Key Vault certificate management
// Get your object ID with: az ad signed-in-user show --query id -o tsv
param deployerPrincipalId = '2e0a26e7-9126-4bb0-998b-46fa1cf64aa2'

// SSL certificate name in Key Vault (set after uploading cert with certbot)
param sslCertificateName = 'storage-poc-cert'

// Tags
param tags = {
  Environment: 'poc'
  Project: 'PrivateStorageSAS'
  ManagedBy: 'Bicep'
}
