#!/usr/bin/env bash
# Run on the Mac AFTER the server has the new Streamline token (~/set-streamline-token.sh).
# Copies the token from the server into the Cloudflare secrets, makes a fresh proxy key for the vacancy
# job, and deploys the locked proxy. No value is shown on screen or saved on this Mac.
set -euo pipefail
SSHKEY="${1:-$HOME/.ssh/LightsailDefaultKey-us-east-1.pem}"
HOST="ubuntu@54.243.31.14"
URL="https://streamline-proxy.psfin.workers.dev"
cd "$(dirname "$0")/../../streamline-proxy"

# The vacancy job must already send the key, or locking the proxy would break it.
gh api repos/PSFIN/desk365-dashboard/contents/scripts/build_vacancy.py --jq .content | base64 -d | grep -q X-Proxy-Key \
  || { echo "The vacancy job on GitHub doesn't send the proxy key yet. Nothing changed."; exit 1; }
npx --yes wrangler whoami | grep -q "not authenticated" && npx --yes wrangler login

for name in STREAMLINE_TOKEN_KEY STREAMLINE_TOKEN_SECRET; do
  value="$(ssh -i "$SSHKEY" "$HOST" "sed -n 's/^$name=//p' ~/streamline.env")"
  [ -n "$value" ] || { echo "$name is missing on the server. Stopped."; exit 1; }
  printf '%s' "$value" | npx --yes wrangler secret put "$name"
done
value="$(openssl rand -hex 32)"
printf '%s' "$value" | gh secret set STREAMLINE_PROXY_KEY --repo PSFIN/desk365-dashboard
printf '%s' "$value" | npx --yes wrangler secret put PROXY_KEY
unset value

cp worker.locked.js worker.js
npx --yes wrangler deploy

code="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL" -d '{"methodName":"GetPropertyList"}')"
echo "Anonymous request now gets HTTP $code (401 means locked)."
gh workflow run track-vacancy.yml --repo PSFIN/desk365-dashboard
echo "Vacancy job started to check the new key."
