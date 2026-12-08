# Gulf Coast ticket system (replacement for Desk365)

A static single-page app (`tickets/index.html` + `style.css` + five small scripts) backed by the Supabase project `gulfcoast-tickets`. No build step.
Sign-in is **Microsoft** (company work accounts, via Supabase's Azure provider, like the meetings tool); what each person can do is decided by the database (row-level security),
not by the page. The page contains only Supabase's public key.

## What it does today

| Area | Status |
|---|---|
| Desk365 history and live mirror (9,704 tickets so far) | Done. Search, filter, sort, open any ticket. A timer on the server copies new and changed Desk365 tickets every 10 minutes (see "Moving off Desk365"). |
| Create a ticket (subject, description, category, priority, assignee, contact, files) | Done. Numbers start at **100001**. |
| Work a ticket: reply, internal note, status, priority, category, assignee, due date, files | Done. Every change is logged in the conversation. |
| **My day** (the default screen): greeting, four counters (my open tickets, due or overdue, my action items, watching), needs attention, my tickets, my action items with tick-off, watching, recent meetings; admins also get open tickets per person. One database call, `my_day()`. | Built, **not yet published** (see "Publishing My day"). |
| Dashboard (the "All tickets" tab): KPI cards, tickets-over-time, status / priority donuts, categories, workload per person, ticket age, needs-attention list. **Every number, bar and slice is a link** to the matching ticket list. | Done. |
| Trash: "Move to Trash" in any ticket, Trash view in the left panel (with count), Restore from the list or the ticket, Undo toast. Nothing is deleted; every trash/restore keeps who and when. Trashed tickets vanish from lists, counts and charts. | Done. |
| Left panel: Overview, ticket views with live counts, active tickets per category, meetings links | Done. Menu button + slide-out on phones. |
| Meetings tab: AI notes from the meeting notes tool, private to attendees. Opens on charts (meetings per week, open vs resolved, items per person, most frequent meetings, "follow up first"); every chart filters the lists below. **Action items and open questions can be marked resolved** (with Undo). | Done. |
| Email notifications (assigned / reply / note / status) | Built, **switched off**. See "Notifications". |
| Receiving email into tickets / customer portal | **Not needed.** Owners, guests and vendors never create tickets; staff create them all. |
| SLA rules / reports | Not built. |

## Files

| File | What |
|---|---|
| `tickets/index.html`, `style.css`, `app.js` (sign-in, ticket list, ticket drawer, new ticket), `dashboard.js` (router, left panel, dashboard), `charts.js` (SVG/HTML charts: donut, bars, columns, KPI cards), `meetings.js` (meetings screens and resolve), `myday.js` (the home page) (+ `gulf-coast-logo.png`, `fonts/`) | The whole UI. Same look as the meetings tool (Plus Jakarta Sans, coastal blue / sunset accent, frosted cards, light + dark). Fonts are self-hosted. Loading feedback: a top progress bar tied to real network requests, skeleton placeholders, button spinners, and a splash while sign-in is checked. |
| `supabase/phase1_access.sql` | Staff allow-list, helper functions, archive read access. |
| `supabase/phase1b_meetings.sql` | `meeting_notes` (private to attendees). |
| `supabase/phase1c_staff_sync.sql` | Columns for the daily Microsoft 365 staff sync. |
| `supabase/phase3a_tickets.sql` | `tickets`, `ticket_categories`, `all_tickets` view, `staff_directory()`. |
| `supabase/phase3b_workflow.sql` | `ticket_activity`, update rules, history, first-response time. |
| `supabase/phase3c_notifications.sql` | `ticket_notifications` queue (filled by triggers). |
| `supabase/phase3d_attachments.sql` | Private storage bucket + `ticket_attachments`. |
| `supabase/phase3f_view_counts.sql` | `ticket_view_counts()`: the live counts on the quick-view pills (All, Open, Pending, Assigned to me, Unassigned, Urgent & High, Resolved, Closed). Counts only what the caller may see. |
| `supabase/phase3g_dashboard.sql` | `ticket_dashboard(days)`: every dashboard number in one call (respects row-level security); `ticket_view_counts()` now also returns active + per-category counts; `meeting_item_status` + `set_meeting_item()` (attendees mark action items / questions resolved; the server records who and when). |
| `supabase/phase3k_items_about_me.sql` | **Action items that name you** from meetings you did not attend. `meeting_notes` stays attendee-only; `meeting_items_about_me()` returns just the single action-item lines (task, owner, due) whose owner or text contains your full name, or your first name when no other active staff member shares it, plus the meeting's title and date. Never the summary, decisions, speakers or other items. `set_meeting_item_about_me()` lets the named person tick such an item resolved. The page shows them under Action items ("Only mine") tagged "not your meeting" and counts them in "Open for me". |
| `supabase/phase3j_watchers.sql` | **Watching**: `ticket_watchers` (who watches which ticket number), `watch_ticket()` / `unwatch_ticket()`, `watched_tickets` view, `ticket_view_counts()` also returns `watching`. Desk365's watcher lists were copied in, and anyone newly added in Desk365 is copied by a trigger while the mirror runs (removals in Desk365 are not mirrored). You can add or remove only yourself. |
| `supabase/phase3i_mine_all.sql` | "Assigned to me" lists every status you own (Open, Pending, Resolved, Closed); `ticket_view_counts()` adds `mine_all` for its count. The dashboard card still counts Open + Pending and opens that subset. |
| `supabase/phase3h_trash.sql` | `ticket_trash` (history of trash / restore), `all_tickets` now hides trashed tickets, `trashed_tickets` view, `trash_ticket()` / `restore_ticket()`, `ticket_view_counts()` also returns `trash`. Anyone who can see a ticket can trash or restore it. |
| `supabase/phase5a_action_items.sql` | `meeting_action_items` (one row per action item, written by the Gulf Coast Notes worker; each person can read only the rows that list them), `my_action_items()` (the one rule for what is "mine"), owner-name matching. See "The worker's table". |
| `supabase/phase5b_my_day.sql` | `due_date` on `all_tickets` / `watched_tickets`; `my_day()`. Run after 5a (and again if phase3g or 3h is ever re-run). |
| `supabase/tests/run_phase5.sh` | Tests 5a + 5b against the project inside one transaction that is always undone. |
| `supabase/phase3e_timezones.sql` | Desk365 times are UTC; the combined view returns real timestamps. |
| `archive/sync_desk365.py` + `archive/deploy_sync.sh` | The Desk365 -> in-house mirror (runs on the server every 10 minutes). |
| `deploy/tickets/` | Caddy block + `deploy.sh` that publishes the page. |

All SQL except `phase5a` and `phase5b` is already applied to the live project; all of it is safe to re-run. The notes server (repo `gulf-coast-notes`)
does the Microsoft 365 work: daily staff sync, copying meeting recaps, and (when enabled) sending notifications.

## Publishing My day

Database first, then the page (the page calls `my_day()` and `my_action_items()`, which do not exist before):

1. Apply `supabase/phase5a_action_items.sql`, then `supabase/phase5b_my_day.sql`.
2. `deploy/tickets/deploy.sh`.

The old page keeps working between the two steps.

## The worker's table: `public.meeting_action_items`

Written by the Gulf Coast Notes worker with the **service key**. Signed-in people can only read rows that list them.

| Column | Type | Notes |
|---|---|---|
| `id` | text, primary key | `<meeting_key>#<index>`; index = 0-based position in `recap.action_items` |
| `meeting_key` | text, required | must already exist in `meeting_notes` (save the meeting first) |
| `idx` | integer | filled by the database from `id`; do not send it |
| `meeting_title` | text, required | |
| `meeting_start` | timestamptz, required | |
| `task` | text, required | |
| `due` | text | as written in the notes |
| `due_date` | date | optional; send it when the due date is certain |
| `owner_name` | text | |
| `assignee_emails` | text[] | stored lowercased |
| `created_at` | timestamptz | filled by the database |

* When a meeting is reprocessed, keep the item order and delete rows that no longer exist (done marks are tied to the position).
* Send rows for **every** item of a meeting, or none: once a meeting has any rows here, only these rows decide who the items belong to.
* **Done** is stored in `meeting_item_status` as (`meeting_key`, `kind = 'action'`, `idx`), the same record the Meetings tab uses.
  Attendees and listed assignees can read and change it; an assignee who did not attend can touch only their own items.

## Who can do what

* **Staff list** (`public.staff`, kept up to date daily from Microsoft 365): only people on it can read anything.
* **Admins** (you, for now): see every ticket including Human Resources.
* **Other staff**: see every ticket except Human Resources (HR tickets are also visible to their creator and assignee).
* **Create / reply / note**: any staff member who can see the ticket. **Change status, priority, category, assignee,
  due date**: same. **Never changeable from the browser**: subject, description, creator, creation time.
* The server, not the page, sets who did something and when, so it can't be faked.
* **Files**: up to 5 per upload, 10 MB each; PDF, images, Word, Excel, PowerPoint, CSV, text only. Private bucket,
  60-second download links. Only people who can see the ticket can open its files.
* **Meetings**: only attendees, no admin override. Someone who did not attend sees only the single action-item lines that are theirs. Transcripts are never stored here.

## Notifications

The database only **queues** them. The notes server sends them from `notes@choosegulfcoast.com`, one email per person
per ticket per minute-check. It does nothing until `TICKET_NOTIFY=true` is set in that server's `.env`.
For a safe first trial set `TICKET_NOTIFY_ONLY=your@address` (everyone else's are marked "skipped"), and set
`TICKETS_URL` so emails link to the page. `npm run notify-tickets -- --dry-run` shows what would be sent.
Nobody is told about their own actions; people can opt out (`staff.notify_email = false`).

## What was tested (all in rolled-back transactions or the browser preview, no real people emailed)

* Access rules for: anonymous visitor, signed-in non-staff, normal staff, assignee, creator, admin (HR visibility,
  spoofed creator/status/date, invalid assignee, forged history entries, blank notes, editing locked columns).
* Notification queue: who is and isn't told (actor, self-assign, opted-out, inactive).
* Attachments: path rules, other-bucket / other-ticket / HR-ticket attempts, oversize records, bucket settings.
* The page, with a fake backend: create, reply, note, status / assignee changes, file checks, downloads, HTML
  in titles / replies shown as plain text.
* **Not tested with a real sign-in or a real file upload** (needs a magic-link email).

## Where it runs

* Page: **https://tickets.choosegulfcoast.com** (Lightsail server, Caddy, automatic HTTPS). Publish changes with
  `deploy/tickets/deploy.sh`.
* Times: Desk365's API gives **UTC**; everything is shown in Eastern time.

## Moving off Desk365

1. **Mirror (now)**: staff keep working in Desk365. `desk365-sync.timer` on the server copies new and changed
   tickets into Supabase every 10 minutes (about 6 Desk365 calls an hour, well inside the allowance). Replies and
   notes written in Desk365 are NOT available through its API, so they are not copied (ask Desk365 for a full export).
   Tickets deleted or merged in Desk365 are not removed here.
2. **Pilot**: a small team works tickets natively (create, reply, assign) while everyone else stays in Desk365.
   Native tickets do not appear in Desk365, so only do this for a team that does not need to share tickets.
3. **Cut-over day** (`supabase/phase4a_cutover.sql`, already applied; nothing runs until someone calls it):
   1. Make sure staff have stopped working in Desk365; wait for one more sync (10 minutes) so the mirror is current.
   2. In the Supabase SQL editor: `select * from public.cutover_desk365_tickets();` is a **dry run** (counts only).
   3. `select * from public.cutover_desk365_tickets(true, array['Open','Pending','Resolved'], true);` converts those tickets into
      working tickets **keeping their Desk365 numbers** and dates, sends no emails, and makes the next new ticket #<highest + 1>
      (use `false` as the last argument to keep new tickets at #100001). Closed tickets stay in the searchable archive.
      It refuses the continue-numbering option if tickets numbered 100001+ already exist, and a second run converts nothing.
   4. Stop the mirror: `sudo systemctl disable --now desk365-sync.timer` on the server.
   5. Switch notifications on (see "Notifications"), and repoint anything that still reads Desk365 (the reminders bot and the
      ticket dashboards) at Supabase.

## Before real use: one-time Microsoft sign-in setup (about 10 minutes)

The page already has the "Sign in with Microsoft" button. It starts working once these three things are done.

**A. Entra admin center** (entra.microsoft.com -> Identity -> Applications -> App registrations): open the SAME app registration the
meetings tool uses (`meetings.choosegulfcoast.com`).
1. **Authentication** -> Web -> **Add URI** -> `https://sfxaaxdkfmddisnntcty.supabase.co/auth/v1/callback` -> Save.
2. **Certificates & secrets** -> **New client secret** -> copy the **Value** right away (shown once).
3. **Overview** -> copy **Application (client) ID** and **Directory (tenant) ID** (`db57adcc-9e98-4c32-81f9-c4edda200fbf`).
4. **Token configuration** -> check an **email** optional claim exists for ID tokens (the meetings tool needs the same; add it if missing).

**B. Supabase** (project `gulfcoast-tickets`):
1. **Authentication -> Sign In / Providers -> Azure** -> Enable. Paste the client ID and the secret value. Set **Azure Tenant URL** to
   `https://login.microsoftonline.com/db57adcc-9e98-4c32-81f9-c4edda200fbf` (the company tenant, never `common`, and no `/v2.0` at the end: Supabase adds that itself). Save.
2. **Authentication -> URL Configuration**: Site URL `https://tickets.choosegulfcoast.com`; Redirect URLs add
   `https://tickets.choosegulfcoast.com/**` (and `http://localhost:3000/**` for local testing).

**C. First test**: open https://tickets.choosegulfcoast.com, click "Sign in with Microsoft", then create -> reply -> change status ->
attach a file -> download it. Then turn on notifications with a pilot list (see "Notifications").

Why single-tenant matters: access rules trust the email Microsoft reports. With the company tenant URL only people in the company
can sign in; the `public.staff` list (synced daily from Microsoft 365) then decides who may see anything.

## Trying the screens without signing in (development only)

`tickets/dev/stub.js` fakes the Supabase calls with realistic numbers. Serve `tickets/` locally, open the page, then in the browser console:
`eval(await (await fetch('/dev/stub.js')).text()); await signInAsStub();`. `deploy.sh` never uploads that folder.
