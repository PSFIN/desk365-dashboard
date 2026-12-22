#!/usr/bin/env bash
# Publishes the support dashboard to desk365.choosegulfcoast.com (Lightsail, 54.243.31.14).
# Usage:  deploy/desk365/deploy.sh [ssh-key]      The web server block is in Caddyfile.block.
set -euo pipefail
KEY="${1:-$HOME/.ssh/LightsailDefaultKey-us-east-1.pem}"
cd "$(dirname "$0")"
HOST="ubuntu@54.243.31.14"
# /var/www/desk365 belongs to root, so upload to a staging folder and install from there.
ssh -i "$KEY" "$HOST" 'mkdir -p ~/desk365-stage'
scp -q -i "$KEY" auth.js dashboard.html dashboard-v2.html "$HOST:desk365-stage/"
ssh -i "$KEY" "$HOST" 'cd ~/desk365-stage && sudo install -m 644 auth.js dashboard.html dashboard-v2.html /var/www/desk365/'
echo "Published. Hard-refresh the page (Cmd+Shift+R) to see it."
