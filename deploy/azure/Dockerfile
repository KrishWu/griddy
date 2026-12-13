# Griddy backend (FastAPI) for Azure Container Apps. Build context is the repo root:
#   docker build -f deploy/azure/Dockerfile -t griddy-api .
# GitHub Actions builds and pushes it to ghcr.io (.github/workflows/backend-image.yml).
# Same layout as Render and local dev: the app runs from backend/, with data/ and ml/ beside it
# (app.DATA_DIR and ml_bridge resolve paths from the repo root). Setup: deploy/azure/README.md.
FROM python:3.13.5-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app
# Dependencies first, so a code-only change reuses the cached install layer.
COPY backend/requirements.txt backend/requirements.txt
COPY backend/requirements/ backend/requirements/
RUN pip install -r backend/requirements.txt

COPY backend/ backend/
COPY ml/ ml/
COPY data/ data/

# Runs uvicorn; on Azure it first writes the Earth Engine key from its secret env var to a file.
COPY --chmod=755 deploy/azure/start.sh /usr/local/bin/griddy-start

WORKDIR /app/backend
EXPOSE 8000
CMD ["griddy-start"]
