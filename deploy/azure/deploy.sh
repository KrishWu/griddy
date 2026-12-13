#!/usr/bin/env bash
# Roll the Azure container app onto the backend image that GitHub Actions built for a commit
# (.github/workflows/backend-image.yml), then wait for /api/health.
# Usage: deploy/azure/deploy.sh [commit]   (default: the latest main commit that changed the image)
# First time: az login, then the one-time setup in deploy/azure/README.md.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RG="${GRIDDY_RG:-griddy}"
APP="${GRIDDY_APP:-griddy-api}"

git -C "$ROOT" fetch -q origin main
if [[ $# -gt 0 ]]; then
  SHA="$(git -C "$ROOT" rev-parse "$1")"
else
  # Same paths the workflow builds on, so the image for this commit exists.
  # --first-parent: on main the workflow runs for (and tags) the merge commit, not the PR's commits.
  SHA="$(git -C "$ROOT" log -1 --first-parent --format=%H origin/main -- \
    backend data ml deploy/azure .dockerignore .github/workflows/backend-image.yml)"
fi
IMAGE="ghcr.io/krishwu/griddy-api:$SHA"
echo "Deploying $IMAGE"

# The ghcr.io login the README's step 3 stored, if any (a public image needs none).
SECRET="$(az containerapp secret list -g "$RG" -n "$APP" --query "[?starts_with(name, 'ghcrio-')].name | [0]" -o tsv)"
if [[ -z "$SECRET" ]]; then
  az containerapp update -g "$RG" -n "$APP" --image "$IMAGE" -o none
else
  # Switch the image and attach the login in one update: while no image used ghcr.io, Azure kept
  # the secret but dropped a registry entry set on its own.
  APP_URL="https://management.azure.com$(az containerapp show -g "$RG" -n "$APP" --query id -o tsv)?api-version=2026-01-01"
  # Read and write the template with the same API version, so it has no fields that version rejects.
  BODY="$(az rest --method get --url "$APP_URL" --query properties.template -o json |
    IMAGE="$IMAGE" SECRET="$SECRET" python3 -I -c '
import json, os, sys
template = json.load(sys.stdin)
container = template["containers"][0]
container["image"] = os.environ["IMAGE"]
# The image starts itself (deploy/azure/start.sh); drop any start command set in Azure.
container.pop("command", None)
container.pop("args", None)
secret = os.environ["SECRET"]
registry = {"server": "ghcr.io", "username": secret.removeprefix("ghcrio-"), "passwordSecretRef": secret}
print(json.dumps({"properties": {"template": template, "configuration": {"registries": [registry]}}}))')"
  az rest --method patch --url "$APP_URL" \
    --headers Content-Type=application/json --body "$BODY" -o none
fi

# Wait for the new revision to be ready, so the health check below isn't answered by the old one.
# (latestReadyRevisionName stays empty on this app, so read the revision's own state.)
LIVE=""
for _ in $(seq 60); do
  LATEST="$(az containerapp show -g "$RG" -n "$APP" --query properties.latestRevisionName -o tsv)"
  read -r REV_IMAGE PROV HEALTH < <(az containerapp revision show -g "$RG" -n "$APP" --revision "$LATEST" \
    --query "[properties.template.containers[0].image, properties.provisioningState, properties.healthState]" \
    -o tsv | paste -s -)
  if [[ "$REV_IMAGE" == "$IMAGE" ]]; then
    [[ "$PROV" == Provisioned && "$HEALTH" == Healthy ]] && { LIVE=1; break; }
    [[ "$PROV" == Failed ]] && break
  fi
  sleep 5
done
if [[ -z "$LIVE" ]]; then
  echo "Revision $LATEST isn't healthy (provisioning: $PROV, health: $HEALTH)." >&2
  echo "Check: az containerapp logs show -g $RG -n $APP --type system" >&2
  exit 1
fi

URL="https://$(az containerapp show -g "$RG" -n "$APP" --query properties.configuration.ingress.fqdn -o tsv)"
echo "Revision $LATEST is healthy. Checking $URL/api/health"
curl -sf --retry 10 --retry-delay 5 --retry-all-errors --max-time 60 "$URL/api/health"
echo
