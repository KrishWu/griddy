# Azure deploy (backend)

The FastAPI backend runs on Azure Container Apps (Consumption plan) under an Azure for Students
subscription. GitHub Actions builds the image from `deploy/azure/Dockerfile` on every push to
`main` that touches the backend, `data/` or `ml/`, and pushes it to GitHub's container registry as
`ghcr.io/krishwu/griddy-api:<commit sha>` (`.github/workflows/backend-image.yml`).
`deploy/azure/deploy.sh` rolls the app onto a new image. The frontend stays on Cloudflare Pages,
whose `/api/*` function forwards here (`deploy/cloudflare-pages`).

The app scales to zero when idle (the first request after a quiet spell waits for it to start)
and runs at most one replica with 1 vCPU and 2 GiB. Costs: Container Apps' monthly free grant
(180,000 vCPU-seconds, 360,000 GiB-seconds, 2 million requests) and Azure's 100 GB of free egress
cover normal use. Azure for Students has no card on file, so its spending limit stops the
subscription instead of billing once the $100 credit is gone. GitHub's container registry is
currently free, with at least a month's notice before that changes.

## One-time setup

1. Sign up for Azure for Students (https://azure.microsoft.com/free/students, school email, no card),
   install the CLI (`brew install azure-cli`) and run `az login`. Check that
   `az account show --query name` says "Azure for Students".
2. Create the app with a placeholder image. Azure for Students only allows westus2, swedencentral,
   norwayeast, canadacentral and francecentral; westus2 is the closest to Cloudflare's US West edge.

   ```bash
   az extension add --name containerapp --upgrade
   az provider register -n Microsoft.App --wait
   az provider register -n Microsoft.OperationalInsights --wait
   az group create -n griddy -l westus2
   az containerapp env create -g griddy -n griddy-env -l westus2
   az containerapp create -g griddy -n griddy-api --environment griddy-env \
     --image mcr.microsoft.com/k8se/quickstart:latest --ingress external --target-port 80 \
     --min-replicas 0 --max-replicas 1 --cpu 1 --memory 2Gi
   ```

3. Let the app pull the private image. Create a classic GitHub token with only the
   `read:packages` scope (https://github.com/settings/tokens; fine-grained tokens don't work with
   ghcr.io), then run this yourself as one line, so the token never lands in shell history or a
   file. Paste the token when it waits; nothing is echoed:

   ```bash
   read -rs GHCR_TOKEN && [ -n "$GHCR_TOKEN" ] && az containerapp registry set -g griddy -n griddy-api --server ghcr.io --username <your GitHub username> --password "$GHCR_TOKEN"; unset GHCR_TOKEN
   ```

   This stores the token as the app secret `ghcrio-<username>`. While the app still runs the
   placeholder, Azure may keep the secret but drop the registry entry itself
   (`az containerapp show -g griddy -n griddy-api --query properties.configuration.registries`
   comes back empty); the first deploy sets it again together with the new image.

   Skipping the token: the repo is public, so the image can be too. After the first build, set the
   `griddy-api` package to public (package page, Package settings, Change visibility) and skip this
   step. GitHub's docs say a public package can't be made private again.

4. Point the app at port 8000 and deploy the latest image:

   ```bash
   az containerapp ingress update -g griddy -n griddy-api --target-port 8000
   deploy/azure/deploy.sh
   ```

5. Point the frontend at the app: set `BACKEND_ORIGIN` in `deploy/cloudflare-pages/wrangler.toml` to
   the app's URL (`az containerapp show -g griddy -n griddy-api --query properties.configuration.ingress.fqdn`)
   and run `scripts/deploy-frontend.sh`.

Optional, Earth Engine (satellite land cover, slope and overlays in Site Intelligence). The
environment runs in express mode, which can't mount secrets as files, so the key goes in as a
secret env var and the image's start script (`deploy/azure/start.sh`) writes it to the file
`EE_SERVICE_ACCOUNT_KEY` names. Copy the service-account JSON key (Render keeps it as the secret
file `ee-key.json`), then run this yourself; it checks the clipboard, stores the key and clears
the clipboard, so the key never lands in a file or shell history:

```bash
pbpaste | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d.get("type")=="service_account" and "private_key" in d' && az containerapp secret set -g griddy -n griddy-api --secrets "ee-key=$(pbpaste)" -o none && pbcopy < /dev/null && echo "Saved. Clipboard cleared."
az containerapp update -g griddy -n griddy-api \
  --set-env-vars EE_PROJECT=gridforge-512605 EE_SERVICE_ACCOUNT_KEY=/tmp/ee-key.json EE_KEY_JSON=secretref:ee-key
```

`/api/site/intel` then reports `"earth_engine": {"configured": true, "ready": true}` in its
`extras`. Never commit the key.

## Deploying and rolling back

Merging to `main` builds a new image but doesn't deploy it: run `deploy/azure/deploy.sh` (or
`deploy/azure/deploy.sh <commit>` for a specific one). To fall back to Render (suspended since
2026-12-13): resume the service in the Render dashboard, then set `BACKEND_ORIGIN` in
`deploy/cloudflare-pages/wrangler.toml` back to `https://griddy-api.onrender.com` and merge; the
frontend redeploys by itself.
