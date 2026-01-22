using './main.bicep'

// ============================================================================
// Parameters for Private Storage SAS POC - Canada Central
// Self-contained deployment with new VNet (10.1.0.0/16)
// ============================================================================

// Use azd environment variables with defaults
param location = readEnvironmentVariable('AZURE_LOCATION', 'canadacentral')
param environmentName = readEnvironmentVariable('AZURE_ENV_NAME', 'poc')
param customDomainName = 'storage-poc.cmw-ms.com'

// VNet address space (non-overlapping with hub 10.0.0.0/16)
param vnetAddressPrefix = '10.1.0.0/16'

// Deployer principal ID for Key Vault certificate management
// Get your object ID with: az ad signed-in-user show --query id -o tsv
param deployerPrincipalId = readEnvironmentVariable('AZURE_PRINCIPAL_ID', '')

// SSL certificate name in Key Vault (leave empty for HTTP-only deployment)
param sslCertificateName = readEnvironmentVariable('SSL_CERTIFICATE_NAME', '')

// Base64-encoded PFX certificate
// Generate with: [Convert]::ToBase64String([IO.File]::ReadAllBytes("cert.pfx"))
// Store in azd env: azd env set SSL_CERTIFICATE_PFX_BASE64 <base64string>
param sslCertificatePfxBase64 = readEnvironmentVariable('SSL_CERTIFICATE_PFX_BASE64', '')

// Password for the PFX certificate
// Store in azd env: azd env set SSL_CERTIFICATE_PASSWORD <password>
param sslCertificatePassword = readEnvironmentVariable('SSL_CERTIFICATE_PASSWORD', '')

// Deployer IP address for Key Vault access when locked down
// Get with: Invoke-RestMethod -Uri 'https://api.ipify.org'
param deployerIpAddress = readEnvironmentVariable('DEPLOYER_IP_ADDRESS', '')

// Lock down Key Vault network access
param lockDownKeyVault = readEnvironmentVariable('LOCK_DOWN_KEY_VAULT', 'true') == 'true'

// Tags
param tags = {
  Environment: environmentName
  Project: 'PrivateStorageSAS'
  ManagedBy: 'Bicep'
}
