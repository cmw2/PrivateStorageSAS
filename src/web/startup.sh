#!/bin/bash
# Startup script for Azure App Service

# Install dependencies
pip install -r requirements.txt

# Run Streamlit on port 8000 (Azure App Service expects this)
# --server.enableCORS=false and --server.enableXsrfProtection=false needed for App Gateway proxy
# --server.enableWebsocketCompression=false helps with some proxy issues
python -m streamlit run app.py \
    --server.port 8000 \
    --server.address 0.0.0.0 \
    --server.headless true \
    --server.enableCORS false \
    --server.enableXsrfProtection false \
    --server.enableWebsocketCompression false
