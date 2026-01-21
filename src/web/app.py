"""
Private Storage SAS POC - Streamlit Application

This app demonstrates:
1. Uploading files to a private Azure Storage Account (via VNet integration)
2. Listing blobs in the container
3. Generating User Delegation SAS URLs
4. Rewriting SAS URLs to use a custom domain (via Application Gateway)
"""

import os
import streamlit as st
from datetime import datetime, timedelta, timezone
from azure.identity import DefaultAzureCredential, ManagedIdentityCredential
from azure.storage.blob import (
    BlobServiceClient,
    ContainerClient,
    generate_blob_sas,
    BlobSasPermissions,
    UserDelegationKey,
)

# =============================================================================
# Configuration
# =============================================================================

STORAGE_ACCOUNT_NAME = os.environ.get("STORAGE_ACCOUNT_NAME", "stcmwstgpoc")
STORAGE_CONTAINER_NAME = os.environ.get("STORAGE_CONTAINER_NAME", "images")
CUSTOM_DOMAIN = os.environ.get("CUSTOM_DOMAIN", "storage-poc.cmw-ms.com")
AZURE_CLIENT_ID = os.environ.get("AZURE_CLIENT_ID")  # User-assigned managed identity

# SAS token validity duration
SAS_EXPIRY_HOURS = 1


# =============================================================================
# Azure Clients
# =============================================================================

@st.cache_resource
def get_credential():
    """Get Azure credential - uses Managed Identity in Azure, DefaultAzureCredential locally."""
    if AZURE_CLIENT_ID:
        # Use user-assigned managed identity
        return ManagedIdentityCredential(client_id=AZURE_CLIENT_ID)
    else:
        # Use default credential chain (for local development)
        return DefaultAzureCredential()


@st.cache_resource
def get_blob_service_client():
    """Get the Blob Service Client."""
    credential = get_credential()
    account_url = f"https://{STORAGE_ACCOUNT_NAME}.blob.core.windows.net"
    return BlobServiceClient(account_url=account_url, credential=credential)


@st.cache_resource
def get_container_client():
    """Get the Container Client."""
    blob_service_client = get_blob_service_client()
    return blob_service_client.get_container_client(STORAGE_CONTAINER_NAME)


# =============================================================================
# Helper Functions
# =============================================================================

def get_user_delegation_key() -> UserDelegationKey:
    """Get a user delegation key for generating SAS tokens."""
    blob_service_client = get_blob_service_client()
    
    # Key valid from now until expiry
    start_time = datetime.now(timezone.utc)
    expiry_time = start_time + timedelta(hours=SAS_EXPIRY_HOURS)
    
    return blob_service_client.get_user_delegation_key(
        key_start_time=start_time,
        key_expiry_time=expiry_time
    )


def generate_sas_url(blob_name: str, use_custom_domain: bool = True) -> str:
    """Generate a User Delegation SAS URL for a blob."""
    user_delegation_key = get_user_delegation_key()
    
    # SAS token expiry
    expiry_time = datetime.now(timezone.utc) + timedelta(hours=SAS_EXPIRY_HOURS)
    
    # Generate SAS token
    sas_token = generate_blob_sas(
        account_name=STORAGE_ACCOUNT_NAME,
        container_name=STORAGE_CONTAINER_NAME,
        blob_name=blob_name,
        user_delegation_key=user_delegation_key,
        permission=BlobSasPermissions(read=True),
        expiry=expiry_time,
    )
    
    # Build URL
    if use_custom_domain and CUSTOM_DOMAIN:
        # Route through Application Gateway
        url = f"https://{CUSTOM_DOMAIN}/{STORAGE_CONTAINER_NAME}/{blob_name}?{sas_token}"
    else:
        # Direct storage URL (only works from within VNet)
        url = f"https://{STORAGE_ACCOUNT_NAME}.blob.core.windows.net/{STORAGE_CONTAINER_NAME}/{blob_name}?{sas_token}"
    
    return url


def list_blobs():
    """List all blobs in the container."""
    container_client = get_container_client()
    return list(container_client.list_blobs())


def upload_blob(file, blob_name: str):
    """Upload a file to the container."""
    container_client = get_container_client()
    blob_client = container_client.get_blob_client(blob_name)
    blob_client.upload_blob(file, overwrite=True)


def delete_blob(blob_name: str):
    """Delete a blob from the container."""
    container_client = get_container_client()
    blob_client = container_client.get_blob_client(blob_name)
    blob_client.delete_blob()


# =============================================================================
# Streamlit UI
# =============================================================================

def main():
    st.set_page_config(
        page_title="Private Storage SAS POC",
        page_icon="🔐",
        layout="wide"
    )
    
    st.title("🔐 Private Storage SAS POC")
    st.markdown("""
    This application demonstrates accessing a **private Azure Storage Account** 
    (no public network access) using **User Delegation SAS** URLs routed through 
    an **Application Gateway**.
    """)
    
    # Sidebar - Configuration info
    with st.sidebar:
        st.header("⚙️ Configuration")
        st.info(f"""
        **Storage Account:** `{STORAGE_ACCOUNT_NAME}`  
        **Container:** `{STORAGE_CONTAINER_NAME}`  
        **Custom Domain:** `{CUSTOM_DOMAIN}`  
        **SAS Expiry:** {SAS_EXPIRY_HOURS} hour(s)
        """)
        
        st.header("🔑 Authentication")
        if AZURE_CLIENT_ID:
            st.success(f"Using Managed Identity\n`{AZURE_CLIENT_ID[:8]}...`")
        else:
            st.warning("Using DefaultAzureCredential")
    
    # Main content - tabs
    tab1, tab2 = st.tabs(["📤 Upload & Browse", "🔗 Generate SAS URLs"])
    
    # ==========================================================================
    # Tab 1: Upload & Browse
    # ==========================================================================
    with tab1:
        col1, col2 = st.columns([1, 2])
        
        with col1:
            st.subheader("📤 Upload File")
            uploaded_file = st.file_uploader(
                "Choose a file to upload",
                type=["jpg", "jpeg", "png", "gif", "pdf", "txt", "json", "csv"]
            )
            
            if uploaded_file:
                blob_name = st.text_input(
                    "Blob name (path in container)",
                    value=uploaded_file.name
                )
                
                if st.button("Upload", type="primary"):
                    with st.spinner("Uploading..."):
                        try:
                            upload_blob(uploaded_file, blob_name)
                            st.success(f"✅ Uploaded `{blob_name}`")
                            st.cache_data.clear()
                        except Exception as e:
                            st.error(f"❌ Upload failed: {e}")
        
        with col2:
            st.subheader("📁 Blobs in Container")
            
            if st.button("🔄 Refresh"):
                st.cache_data.clear()
            
            try:
                blobs = list_blobs()
                
                if not blobs:
                    st.info("Container is empty. Upload some files!")
                else:
                    for blob in blobs:
                        col_name, col_size, col_actions = st.columns([3, 1, 2])
                        
                        with col_name:
                            st.text(blob.name)
                        
                        with col_size:
                            size_kb = blob.size / 1024
                            st.text(f"{size_kb:.1f} KB")
                        
                        with col_actions:
                            if st.button("🗑️", key=f"delete_{blob.name}", help="Delete"):
                                try:
                                    delete_blob(blob.name)
                                    st.success(f"Deleted {blob.name}")
                                    st.rerun()
                                except Exception as e:
                                    st.error(f"Delete failed: {e}")
                                    
            except Exception as e:
                st.error(f"❌ Failed to list blobs: {e}")
                st.exception(e)
    
    # ==========================================================================
    # Tab 2: Generate SAS URLs
    # ==========================================================================
    with tab2:
        st.subheader("🔗 Generate SAS URLs")
        
        st.markdown("""
        Generate **User Delegation SAS** URLs for blobs. These URLs:
        - Are signed using the managed identity (no storage keys!)
        - Route through the Application Gateway using the custom domain
        - Expire after the configured duration
        """)
        
        use_custom_domain = st.checkbox("Use custom domain (via App Gateway)", value=True)
        
        try:
            blobs = list_blobs()
            
            if not blobs:
                st.info("No blobs to generate URLs for. Upload some files first!")
            else:
                for blob in blobs:
                    with st.expander(f"📄 {blob.name}"):
                        try:
                            sas_url = generate_sas_url(blob.name, use_custom_domain)
                            
                            st.code(sas_url, language=None)
                            
                            col1, col2 = st.columns(2)
                            with col1:
                                st.markdown(f"[🔗 Open Link]({sas_url})")
                            with col2:
                                # Copy button (requires clipboard API)
                                st.caption("Copy the URL above to share")
                                
                        except Exception as e:
                            st.error(f"Failed to generate SAS: {e}")
                            
        except Exception as e:
            st.error(f"❌ Failed to list blobs: {e}")
            st.exception(e)
    
    # Footer
    st.divider()
    st.caption(f"🕐 Server time: {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%S UTC')}")


if __name__ == "__main__":
    main()
