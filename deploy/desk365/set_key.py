# Runs on the server. Reads a new Desk365 API key from stdin, tests it, and saves it for the two background jobs.
# The key is never printed and never appears on a command line. Used by install_key.sh.
import os, re, sys, urllib.error, urllib.request

key = sys.stdin.read().strip()
if not re.fullmatch(r"[A-Za-z0-9_\-+=.]{32,200}", key):
    sys.exit("The clipboard doesn't hold a Desk365 API key. Copy the key, then run the command again.")
# Desk365 only accepts a ticket_count of 30, 50 or 100; anything else is answered with HTTP 400.
req = urllib.request.Request("https://gulfcoast.desk365.io/apis/v3/tickets?ticket_count=30",
                             headers={"Authorization": key, "Accept": "application/json"})
try:
    urllib.request.urlopen(req, timeout=30).close()
except urllib.error.HTTPError as e:
    # Say which problem it is (never printing either key): the old key copied again, or a new one not yet accepted.
    previous = ""
    for path in ("~/desk365-bot/.env", "~/desk365-sync/.env"):
        try:
            for line in open(os.path.expanduser(path)):
                if line.startswith("DESK365_API_KEY="):
                    previous = previous or line.split("=", 1)[1].strip().strip("\"'")
        except OSError:
            pass
    if not previous:
        hint = "There is no earlier key on the server to compare it with."
    elif key == previous:
        hint = "What you copied is the OLD key: Desk365 isn't showing the new one yet."
    else:
        hint = "What you copied is different from the old key, so Desk365 hasn't activated it (or only part of it was copied)."
    said = e.read(600).decode("utf-8", "replace").replace(key, "***").strip()
    if e.code not in (401, 403):
        hint = "This may not be a problem with the key: see what Desk365 said below."
    sys.exit(f"The key test failed (HTTP {e.code}). Nothing was changed.\n{hint}\nCopied text: {len(key)} characters; old key: {len(previous)}.\nDesk365 said: {said}")

for path, drop in (("~/desk365-sync/.env", ("DESK365_API_KEY=", "DESK365_BASE=")),
                   ("~/desk365-bot/.env", ("DESK365_API_KEY=",))):
    p = os.path.expanduser(path)
    lines = [l for l in open(p).read().splitlines() if not l.startswith(drop)] + ["DESK365_API_KEY=" + key]
    fd = os.open(p + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(p + ".new", p)
    print("saved in", path)
