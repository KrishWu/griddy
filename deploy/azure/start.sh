#!/bin/sh
# Starts the backend in the Azure image (deploy/azure/Dockerfile). Azure's express environments
# can't mount secrets as files, so the Earth Engine key arrives as the secret env var EE_KEY_JSON;
# write it to the file EE_SERVICE_ACCOUNT_KEY names (readable only by this user), then drop the
# variable so the app's environment doesn't carry it. Without EE_KEY_JSON, nothing changes.
set -e
if [ -n "${EE_KEY_JSON:-}" ] && [ -n "${EE_SERVICE_ACCOUNT_KEY:-}" ]; then
  (umask 077 && printf %s "$EE_KEY_JSON" > "$EE_SERVICE_ACCOUNT_KEY")
fi
unset EE_KEY_JSON
exec uvicorn app.main:app --host 0.0.0.0 --port 8000
