# Private Storage SAS POC - Quickstart Guide

This guide walks you through deploying the Private Storage SAS POC infrastructure using Azure Developer CLI (azd).

## Prerequisites

- [Azure CLI](https://docs.microsoft.com/cli/azure/install-azure-cli) installed
- [Azure Developer CLI (azd)](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd) installed
- [Bicep CLI](https://learn.microsoft.com/azure/azure-resource-manager/bicep/install) installed
- An SSL certificate in PFX format for `storage-poc.cmw-ms.com`
- Access to update DNS records for your domain

## Architecture

```
Internet → App Gateway (Public IP) → Private Endpoints → App Service / Storage
                                            ↓
                                      Private DNS Zones
```

All backend services (App Service, Storage, Key Vault) are accessible only via private endpoints. The Application Gateway is the only public entry point.

## Deployment Steps

### 1. Prepare Your SSL Certificate

**Important:** Azure Key Vault certificate import is not supported via ARM/Bicep templates. Instead, we store the PFX as a secret, which requires a **password-less PFX file**.

**If you have certbot PEM files (cert.pem, privkey.pem, fullchain.pem):**

Convert to a password-less PFX format using OpenSSL via WSL:

```powershell
# Convert PEM to password-less PFX using WSL
# Update the paths to match your certbot certificate location
wsl openssl pkcs12 -export -out /mnt/c/repos/ca-cchcs/PrivateStorageSAS/storage-poc-cert.pfx -inkey /mnt/c/Certbot/live/storage-poc.cmw-ms.com/privkey.pem -in /mnt/c/Certbot/live/storage-poc.cmw-ms.com/cert.pem -certfile /mnt/c/Certbot/live/storage-poc.cmw-ms.com/fullchain.pem -passout pass:
```

> **Note:** The `-passout pass:` creates a PFX with no password, which is required for the Key Vault secret approach.

**Then convert PFX to Base64:**

```powershell
$pfxBase64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\repos\ca-cchcs\PrivateStorageSAS\storage-poc-cert.pfx"))
```

**If you already have a PFX file with a password:**

You need to re-export it without a password:

```powershell
# Export existing PFX to PEM, then re-create without password
wsl openssl pkcs12 -in /mnt/c/path/to/your.pfx -out /tmp/cert.pem -nodes
wsl openssl pkcs12 -export -in /tmp/cert.pem -out /mnt/c/repos/ca-cchcs/PrivateStorageSAS/storage-poc-cert.pfx -passout pass:

$pfxBase64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\repos\ca-cchcs\PrivateStorageSAS\storage-poc-cert.pfx"))
```

### 2. Initialize Azure Developer CLI Environment

```powershell
cd c:\repos\ca-cchcs\PrivateStorageSAS

# Create a new azd environment
azd env new poc

# Set required environment variables
azd env set AZURE_LOCATION canadacentral
azd env set AZURE_PRINCIPAL_ID $(az ad signed-in-user show --query id -o tsv)
azd env set DEPLOYER_IP_ADDRESS $(Invoke-RestMethod -Uri 'https://api.ipify.org')
```

### 3. Configure SSL Certificate

```powershell
# Set certificate name (must match what you use in Key Vault)
azd env set SSL_CERTIFICATE_NAME storage-poc-cert

# Set the base64-encoded PFX (use the $pfxBase64 variable from step 1)
azd env set SSL_CERTIFICATE_PFX_BASE64 $pfxBase64

# Set empty password (required - password-less PFX)
azd env set SSL_CERTIFICATE_PASSWORD ''

# Lock down Key Vault from the start
azd env set LOCK_DOWN_KEY_VAULT true
```

### 4. Deploy Infrastructure and Application

```powershell
azd up
```

This deploys:
- Virtual Network with 3 subnets
- Application Gateway with SSL termination
- App Service (Python/Streamlit) with private endpoint
- Storage Account with private endpoint
- Key Vault with private endpoint and SSL certificate
- Private DNS Zones for internal resolution
- Log Analytics and Application Insights

Deployment takes approximately 15-20 minutes.

### 5. Configure DNS

After deployment, get the Application Gateway public IP:

```powershell
az network public-ip show -g rg-cmwstgpoc -n pip-agw-cmwstgpoc --query ipAddress -o tsv
```

Update your DNS provider (e.g., GoDaddy) with an A record:
- **Host:** `storage-poc`
- **Type:** A
- **Value:** `<App Gateway Public IP>`
- **TTL:** 600 (or your preference)

### 6. Verify Deployment

Wait a few minutes for DNS propagation, then test:

```powershell
# Should return 200
curl -s -o nul -w "%{http_code}" https://storage-poc.cmw-ms.com/

# Direct access should be blocked (403)
curl -s -o nul -w "%{http_code}" https://app-cmwstgpoc.azurewebsites.net/
```

## Environment Variables Reference

| Variable | Description | Required |
|----------|-------------|----------|
| `AZURE_LOCATION` | Azure region (default: canadacentral) | Yes |
| `AZURE_PRINCIPAL_ID` | Your Azure AD object ID for Key Vault access | Yes |
| `DEPLOYER_IP_ADDRESS` | Your IP for Key Vault access when locked down | Yes |
| `SSL_CERTIFICATE_NAME` | Certificate name in Key Vault | For HTTPS |
| `SSL_CERTIFICATE_PFX_BASE64` | Base64-encoded PFX certificate | For HTTPS |
| `SSL_CERTIFICATE_PASSWORD` | PFX certificate password | For HTTPS |
| `LOCK_DOWN_KEY_VAULT` | Lock Key Vault network access (default: true) | No |

## HTTP-Only Deployment (No SSL)

To deploy without HTTPS (for testing):

```powershell
azd env set SSL_CERTIFICATE_NAME ""
azd env set SSL_CERTIFICATE_PFX_BASE64 ""
azd env set SSL_CERTIFICATE_PASSWORD ""
azd up
```

The Application Gateway will only listen on HTTP (port 80).

## Redeployment

To update the deployment after making changes:

```powershell
azd up
```

This will:
- Update infrastructure if Bicep files changed
- Redeploy the application code

## Clean Up

To delete all resources:

```powershell
azd down --purge
```

## Troubleshooting

### App Gateway shows unhealthy backend
- Check that private DNS zones are linked to the VNet
- Verify App Service private endpoint is created
- Check health probe path (`/_stcore/health` for Streamlit)

### Can't access Key Vault after deployment
- Verify your IP is current: `Invoke-RestMethod -Uri 'https://api.ipify.org'`
- Update deployer IP: `azd env set DEPLOYER_IP_ADDRESS <new-ip>` then `azd up`

### 503 errors from App Service
- Check container logs: `az webapp log tail -g rg-cmwstgpoc -n app-cmwstgpoc`
- Verify startup command is correct in App Service configuration

### WebSocket disconnections
- App Gateway timeout is set to 180s for WebSocket support
- App Service has `webSocketsEnabled: true`
