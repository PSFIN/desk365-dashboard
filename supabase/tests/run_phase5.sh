#!/usr/bin/env bash
# Runs phase5a + phase5b + their tests against the project in ONE transaction that always ends in an error, so the
# database is left exactly as it was. Needs the Supabase CLI, signed in.   Usage: supabase/tests/run_phase5.sh
set -euo pipefail
cd "$(dirname "$0")/.."
REF=sfxaaxdkfmddisnntcty
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
{
  echo "begin;"
  cat tests/phase5_before.sql phase5a_action_items.sql phase5b_my_day.sql tests/phase5_after.sql tests/phase5_tests.sql
  cat <<'SQL'
do $$ begin
  raise exception 'PHASE5RESULT %', (select jsonb_build_object(
    'passed', count(*) filter (where ok), 'failed', count(*) filter (where not ok),
    'failures', coalesce(jsonb_agg(jsonb_build_object('test', name, 'got', info) order by n) filter (where not ok), '[]'),
    'real_data', (select jsonb_agg(to_jsonb(c)) from t_compare c)) from t_res);
end $$;
SQL
} > "$tmp"
{ supabase db query --linked --project-ref "$REF" -f "$tmp" 2>&1 || true; } | python3 -I -c '
import json, re, sys
out = sys.stdin.read()
i = out.find("{\"_tag\"")
msg = out
if i >= 0:
    try:
        msg = json.loads(out[i:].split("\n")[0])["error"]["message"]
        msg = json.loads(msg[msg.index("{"):])["message"]
    except Exception:
        pass
if "PHASE5RESULT" not in msg:
    print("The test script did not finish:\n" + msg[-3000:]); sys.exit(1)
r = json.JSONDecoder().raw_decode(msg[msg.index("PHASE5RESULT") + 13:])[0]
print("passed %d, failed %d" % (r["passed"], r["failed"]))
for f in r["failures"]: print("  FAIL:", f["test"], "->", f["got"])
for row in r["real_data"] or []: print("  real data:", row)
sys.exit(1 if r["failed"] else 0)
'
