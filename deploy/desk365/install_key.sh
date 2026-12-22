#!/usr/bin/env bash
# Installs a new Desk365 API key from the Mac's clipboard onto the server, restarts the two background jobs
# (ticket copy every 10 minutes, overdue reminders) and clears the clipboard.
# Usage: copy the key in Desk365 Admin, then run   deploy/desk365/install_key.sh
set -euo pipefail
SSHKEY="${1:-$HOME/.ssh/LightsailDefaultKey-us-east-1.pem}"
HOST="ubuntu@54.243.31.14"
cd "$(dirname "$0")"
scp -q -i "$SSHKEY" set_key.py "$HOST:desk365-sync/set_key.py"
NEW="$(pbpaste | tr -d '[:space:]')"
printf '%s' "$NEW" | ssh -i "$SSHKEY" "$HOST" 'python3 -I ~/desk365-sync/set_key.py'
unset NEW
printf '' | pbcopy
ssh -i "$SSHKEY" "$HOST" 'sudo systemctl enable --now desk365-sync.timer desk365-reminders.timer >/dev/null 2>&1 && sudo systemctl start desk365-sync.service && journalctl -u desk365-sync --no-pager -n 4 -o cat'
echo "Done. The clipboard has been cleared."
