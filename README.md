# Private Storage SAS POC

This POC demonstrates accessing an Azure Storage Account via SAS URLs when the storage account is only accessible via private networking, using an Application Gateway as the public ingress point.

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────────────────┐
│                              INTERNET                                            │
└─────────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      │ HTTPS (storage-poc.cmw-ms.com)
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│                         APPLICATION GATEWAY                                      │
│                    (AppGatewaySubnet: 10.0.9.0/27)                              │
│                                                                                  │
│  ┌──────────────────────┐    ┌──────────────────────┐                          │
│  │   Listener (443)     │    │   SSL Certificate    │                          │
│  │ storage-poc.cmw-ms.com    │   (from Key Vault)   │                          │
│  └──────────────────────┘    └──────────────────────┘                          │
│                                                                                  │
│  ┌─────────────────────────────────────────────────────────────────────────┐   │
│  │                         PATH-BASED ROUTING                               │   │
│  │  /images/*  ──────────────────────────►  Storage Backend Pool            │   │
│  │  /*         ──────────────────────────►  App Service Backend Pool        │   │
│  └─────────────────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────────────────┘
                          │                              │
                          │ (Private)                    │ (Private)
                          ▼                              ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│                              VNET: vnet-hub-eus2                                │
│                                                                                  │
│  ┌─────────────────────────────────────────────────────────────────────────┐   │
│  │                    services subnet (10.0.2.0/24)                         │   │
│  │                        PRIVATE ENDPOINTS                                  │   │
│  │                                                                           │   │
│  │  ┌─────────────┐   ┌─────────────┐   ┌─────────────┐                    │   │
│  │  │  Storage    │   │  Key Vault  │   │ App Service │                    │   │
│  │  │  Blob PE    │   │     PE      │   │     PE      │                    │   │
│  │  └─────────────┘   └─────────────┘   └─────────────┘                    │   │
│  └─────────────────────────────────────────────────────────────────────────┘   │
│                                                                                  │
│  ┌─────────────────────────────────────────────────────────────────────────┐   │
│  │                   appservice subnet (10.0.4.0/24)                        │   │
│  │                      VNET INTEGRATION                                     │   │
│  │                                                                           │   │
│  │  ┌─────────────────────────────────────────────────────────────────┐    │   │
│  │  │                     APP SERVICE                                  │    │   │
│  │  │                   (Python/Streamlit)                             │    │   │
│  │  │                                                                  │    │   │
│  │  │  • Upload files to blob storage                                  │    │   │
│  │  │  • Generate User Delegation SAS URLs                             │    │   │
│  │  │  • Uses Managed Identity for auth                                │    │   │
│  │  └─────────────────────────────────────────────────────────────────┘    │   │
│  └─────────────────────────────────────────────────────────────────────────┘   │
│                                                                                  │
└─────────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      │ Private DNS Resolution
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│                          PRIVATE DNS ZONES                                       │
│                         (rg-hub-eus2 - existing)                                │
│                                                                                  │
│  • privatelink.blob.core.windows.net                                            │
│  • privatelink.vaultcore.azure.net                                              │
│  • privatelink.azurewebsites.net                                                │
└─────────────────────────────────────────────────────────────────────────────────┘
```

## Configuration Summary

| Setting | Value |
|---------|-------|
| **Region** | East US 2 |
| **Custom Domain** | `storage-poc.cmw-ms.com` |
| **SSL Certificate** | Let's Encrypt (stored in Key Vault) |
| **Blob Container** | `images` |
| **Authentication** | Managed Identity + RBAC (no storage keys) |

### Resource Groups

| Resource Group | Purpose |
|---------------|---------|
| `rg-hub-eus2` (existing) | VNet, Subnets, Private DNS Zones |
| `rg-cmwstgpoc` (new) | All POC resources |

### Subnets (existing in vnet-hub-eus2)

| Subnet | CIDR | Purpose |
|--------|------|---------|
| `AppGatewaySubnet` | 10.0.9.0/27 | Application Gateway |
| `appservice` | 10.0.4.0/24 | App Service VNet Integration |
| `services` | 10.0.2.0/24 | Private Endpoints |

### Private DNS Zones (existing in rg-hub-eus2)

| Zone | Purpose |
|------|---------|
| `privatelink.blob.core.windows.net` | Storage Account |
| `privatelink.vaultcore.azure.net` | Key Vault |
| `privatelink.azurewebsites.net` | App Service |

### Resources to Create (in rg-cmwstgpoc)

| Resource | Name | Notes |
|----------|------|-------|
| Storage Account | `stcmwstgpoc` | Private endpoint, no public access |
| Key Vault | `kv-cmwstgpoc` | Stores SSL cert, private endpoint |
| App Service Plan | `asp-cmwstgpoc` | S1 tier (VNet integration capable) |
| App Service | `app-cmwstgpoc` | Python, VNet integrated, private endpoint |
| Application Gateway | `agw-cmwstgpoc` | Public IP, path-based routing |
| Public IP | `pip-agw-cmwstgpoc` | Static, Standard SKU |
| Managed Identity | `id-cmwstgpoc` | For App Service |

### RBAC Role Assignments

| Principal | Resource | Role |
|-----------|----------|------|
| App Service (MI) | Storage Account | Storage Blob Data Contributor |
| App Service (MI) | Storage Account | Storage Blob Delegator (for User Delegation SAS) |
| App Service (MI) | Key Vault | Key Vault Secrets User |
| Application Gateway | Key Vault | Key Vault Secrets User (for SSL cert) |

---

## Project Structure

```
PrivateStorageSAS/
├── README.md                          # This file
├── azure.yaml                         # azd project configuration
├── .azure/                            # azd environment configs (generated)
├── infra/
│   ├── main.bicep                     # Main orchestration
│   ├── main.parameters.json           # Parameters file
│   ├── abbreviations.json             # Resource naming abbreviations
│   │
│   ├── core/
│   │   ├── network/
│   │   │   └── private-endpoint.bicep # Reusable PE module
│   │   ├── security/
│   │   │   └── role-assignment.bicep  # Reusable RBAC module
│   │   └── host/
│   │       └── appservice.bicep       # App Service module
│   │
│   └── modules/
│       ├── storage.bicep              # Storage account + container + PE
│       ├── keyvault.bicep             # Key Vault + PE
│       ├── appservice.bicep           # App Service + Plan + VNet integration + PE
│       └── appgateway.bicep           # Application Gateway + routing rules
│
├── src/
│   └── web/
│       ├── app.py                     # Streamlit application
│       ├── requirements.txt           # Python dependencies
│       └── startup.sh                 # App Service startup script
│
└── scripts/
    ├── generate-cert.ps1              # Let's Encrypt certificate generation
    └── upload-cert.ps1                # Upload cert to Key Vault
```

---

## Implementation Checklist

### Phase 0: Pre-Deployment Setup

- [ ] **0.1** Generate Let's Encrypt SSL certificate for `storage-poc.cmw-ms.com`
- [ ] **0.2** Ensure Azure CLI is logged in to correct subscription
- [ ] **0.3** Ensure azd CLI is installed

### Phase 1: Infrastructure (Bicep)

- [ ] **1.1** Create `azure.yaml` (azd configuration)
- [ ] **1.2** Create `infra/main.bicep` (orchestration)
- [ ] **1.3** Create `infra/main.parameters.json`
- [ ] **1.4** Create `infra/modules/storage.bicep`
  - Storage account with public network disabled
  - Blob container named `images`
  - Private endpoint on services subnet
  - DNS zone group for blob
- [ ] **1.5** Create `infra/modules/keyvault.bicep`
  - Key Vault with RBAC authorization
  - Private endpoint on services subnet
  - DNS zone group
- [ ] **1.6** Create `infra/modules/appservice.bicep`
  - App Service Plan (S1)
  - App Service (Python 3.11)
  - System-assigned Managed Identity
  - VNet integration to appservice subnet
  - Private endpoint on services subnet
  - App settings for storage account name, custom domain
- [ ] **1.7** Create `infra/modules/appgateway.bicep`
  - Public IP (Standard, Static)
  - Application Gateway v2
  - HTTP Settings with host header override
  - Backend pools (App Service, Storage)
  - Path-based routing rules
  - SSL certificate from Key Vault
- [ ] **1.8** Create `infra/core/` reusable modules
- [ ] **1.9** Add subnet delegation for App Service (if not exists)
- [ ] **1.10** Create RBAC role assignments

### Phase 2: Application (Python/Streamlit)

- [ ] **2.1** Create `src/web/requirements.txt`
- [ ] **2.2** Create `src/web/app.py` (Streamlit app)
  - File upload functionality
  - List blobs in container
  - Generate User Delegation SAS URLs
  - Rewrite SAS URLs to use custom domain
- [ ] **2.3** Create `src/web/startup.sh`

### Phase 3: Deployment Scripts

- [ ] **3.1** Create `scripts/generate-cert.ps1` (Let's Encrypt)
- [ ] **3.2** Create `scripts/upload-cert.ps1` (upload to Key Vault)

### Phase 4: Deploy & Test

- [ ] **4.1** Run `azd up` to deploy infrastructure
- [ ] **4.2** Upload SSL certificate to Key Vault
- [ ] **4.3** Add DNS CNAME record: `storage-poc.cmw-ms.com` → App Gateway public IP
- [ ] **4.4** Test App Service via Application Gateway
- [ ] **4.5** Test file upload
- [ ] **4.6** Test SAS URL generation and download

---

## Pre-Deployment: SSL Certificate Generation

Before deploying, generate a Let's Encrypt certificate using DNS challenge:

### Option 1: Using Certbot (WSL/Linux)

```bash
# Install certbot
sudo apt-get update
sudo apt-get install certbot

# Generate certificate (DNS challenge - you'll add a TXT record)
sudo certbot certonly --manual --preferred-challenges dns \
  -d storage-poc.cmw-ms.com

# Follow prompts to add TXT record to your DNS zone
# Certificate will be saved to /etc/letsencrypt/live/storage-poc.cmw-ms.com/

# Convert to PFX for Azure
sudo openssl pkcs12 -export \
  -out storage-poc.pfx \
  -inkey /etc/letsencrypt/live/storage-poc.cmw-ms.com/privkey.pem \
  -in /etc/letsencrypt/live/storage-poc.cmw-ms.com/fullchain.pem \
  -password pass:YourSecurePassword123!
```

### Option 2: Using win-acme (Windows)

```powershell
# Download win-acme from https://www.win-acme.com/
# Run interactively and choose DNS validation
```

---

## Deployment Steps

### 1. Initialize azd

```powershell
cd c:\repos\ca-cchcs\PrivateStorageSAS
azd init
```

### 2. Set environment variables

```powershell
azd env set AZURE_SUBSCRIPTION_ID "1f0103b9-da9c-4744-afbe-e6f3d617d67c"
azd env set AZURE_LOCATION "eastus2"
```

### 3. Deploy infrastructure and application

```powershell
azd up
```

### 4. Upload SSL Certificate to Key Vault

```powershell
# After deployment, upload the PFX certificate
az keyvault certificate import `
  --vault-name kv-cmwstgpoc `
  --name ssl-cert `
  --file storage-poc.pfx `
  --password "YourSecurePassword123!"
```

### 5. Add DNS Record

In your `cmw-ms.com` DNS zone (other tenant), add:

| Type | Name | Value |
|------|------|-------|
| A or CNAME | `storage-poc` | `<Application Gateway Public IP>` |

### 6. Test

1. Navigate to `https://storage-poc.cmw-ms.com`
2. Upload a file
3. Click "Get SAS URL" for a file
4. Verify the link opens and downloads the file

---

## How SAS URL Routing Works

1. **App generates SAS URL**:
   ```
   Original: https://stcmwstgpoc.blob.core.windows.net/images/file.jpg?sv=...&sig=...
   Rewritten: https://storage-poc.cmw-ms.com/images/file.jpg?sv=...&sig=...
   ```

2. **User clicks link** → Request goes to Application Gateway

3. **App Gateway routes** based on path:
   - `/images/*` → Backend pool: Storage Account private endpoint
   - Host header overwritten to `stcmwstgpoc.blob.core.windows.net`

4. **Storage validates SAS** → File returned through App Gateway

---

## Troubleshooting

### App Gateway returns 502 Bad Gateway
- Check backend health in Azure Portal
- Verify private endpoints are correctly configured
- Check NSG rules on subnets

### SAS URL returns 403 Forbidden
- Verify the host header override is configured
- Check RBAC roles for managed identity
- Ensure SAS token is generated with correct permissions

### Can't resolve custom domain
- Verify DNS CNAME/A record is created
- Check DNS propagation: `nslookup storage-poc.cmw-ms.com`

---

## Cost Estimate (Monthly)

| Resource | SKU | Estimated Cost |
|----------|-----|----------------|
| Application Gateway | Standard_v2 | ~$180 |
| App Service Plan | S1 | ~$73 |
| Storage Account | Standard LRS | ~$5 |
| Key Vault | Standard | ~$3 |
| Public IP | Standard | ~$4 |
| **Total** | | **~$265/month** |

*Note: Application Gateway is the most expensive component. For cost savings during non-demo periods, you can stop the App Gateway.*

---

## Cleanup

```powershell
# Delete all POC resources
azd down

# Note: This won't affect the existing hub resources (VNet, DNS zones)
```
