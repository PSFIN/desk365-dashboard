-- Phase 5a: action items per person (`meeting_action_items`), one name-matching rule, and my_action_items().
-- For the `gulfcoast-tickets` Supabase project. Safe to re-run. Needs phase1, phase1b, phase3g and phase3k first.
-- Tests: supabase/tests/phase5_tests.sql (everything there is rolled back).
--
-- Who writes: the Gulf Coast Notes worker, with the service_role key, AFTER it has saved the meeting in meeting_notes.
--   id              '<meeting_key>#<index>'  index = position in recap.action_items, starting at 0
--   Send: id, meeting_key, meeting_title, meeting_start, task, due, due_date, owner_name, assignee_emails.
--   Never send idx or created_at. Upsert on id; delete a meeting's leftover rows when it has fewer items than before;
--   keep item order stable, because "done" is remembered by position.
--
-- Privacy: you can read a row only if your email is in assignee_emails. meeting_notes stays attendee-only (unchanged).

create extension if not exists fuzzystrmatch with schema extensions;   -- levenshtein(), for close spellings

-- 1. The table --------------------------------------------------------------------------------------------------------
create table if not exists public.meeting_action_items (
  id              text primary key,
  meeting_key     text not null references public.meeting_notes (key) on delete cascade,
  idx             integer not null generated always as ((substring(id from '#([0-9]{1,6})$'))::integer) stored,
  meeting_title   text not null,
  meeting_start   timestamptz not null,
  task            text not null,
  due             text,                       -- as written in the notes ("Before Tuesday")
  due_date        date,                       -- the real date, when the worker can tell
  owner_name      text,
  assignee_emails text[] not null default '{}',   -- lower-cased by the trigger below
  created_at      timestamptz not null default now(),
  constraint meeting_action_items_id_matches check (id = meeting_key || '#' || idx::text)
);
create index if not exists meeting_action_items_assignees_idx on public.meeting_action_items using gin (assignee_emails);
create index if not exists meeting_action_items_meeting_idx   on public.meeting_action_items (meeting_key);

create or replace function public.meeting_action_items_lower_emails() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.assignee_emails := coalesce((select array_agg(distinct lower(btrim(e))) from unnest(new.assignee_emails) e where btrim(coalesce(e, '')) <> ''), '{}');
  return new;
end;
$$;
revoke all on function public.meeting_action_items_lower_emails() from public, anon, authenticated;
drop trigger if exists meeting_action_items_lower_emails on public.meeting_action_items;
create trigger meeting_action_items_lower_emails before insert or update on public.meeting_action_items
  for each row execute function public.meeting_action_items_lower_emails();

alter table public.meeting_action_items enable row level security;
drop policy if exists meeting_action_items_select on public.meeting_action_items;
create policy meeting_action_items_select on public.meeting_action_items for select to authenticated
  using (public.is_staff() and lower(coalesce(auth.jwt() ->> 'email', '')) = any (assignee_emails));

revoke all on public.meeting_action_items from public, anon, authenticated;
grant select on public.meeting_action_items to authenticated;          -- no insert / update / delete from the browser
grant all    on public.meeting_action_items to service_role;

-- 2. "Done" status: attendees as before, plus an assignee for exactly their own item ----------------------------------
-- The subquery on meeting_action_items is itself filtered by that table's policy, so it only ever finds the caller's rows.
drop policy if exists meeting_item_status_select on public.meeting_item_status;
create policy meeting_item_status_select on public.meeting_item_status for select to authenticated
  using (
    exists (select 1 from public.meeting_notes m where m.key = meeting_item_status.meeting_key)
    or (kind = 'action' and exists (select 1 from public.meeting_action_items a
          where a.meeting_key = meeting_item_status.meeting_key and a.idx = meeting_item_status.idx))
  );

drop policy if exists meeting_item_status_insert on public.meeting_item_status;
create policy meeting_item_status_insert on public.meeting_item_status for insert to authenticated
  with check (
    public.is_staff() and (
      exists (select 1 from public.meeting_notes m where m.key = meeting_item_status.meeting_key)
      or (kind = 'action' and exists (select 1 from public.meeting_action_items a
            where a.meeting_key = meeting_item_status.meeting_key and a.idx = meeting_item_status.idx)))
  );

drop policy if exists meeting_item_status_update on public.meeting_item_status;
create policy meeting_item_status_update on public.meeting_item_status for update to authenticated
  using (
    exists (select 1 from public.meeting_notes m where m.key = meeting_item_status.meeting_key)
    or (kind = 'action' and exists (select 1 from public.meeting_action_items a
          where a.meeting_key = meeting_item_status.meeting_key and a.idx = meeting_item_status.idx))
  )
  with check (
    public.is_staff() and (
      exists (select 1 from public.meeting_notes m where m.key = meeting_item_status.meeting_key)
      or (kind = 'action' and exists (select 1 from public.meeting_action_items a
            where a.meeting_key = meeting_item_status.meeting_key and a.idx = meeting_item_status.idx)))
  );

-- 3. The one place that decides who a name in the notes means ---------------------------------------------------------
create or replace function public.norm_name(p text) returns text
language sql immutable set search_path = '' as $$
  select btrim(regexp_replace(regexp_replace(lower(coalesce(p, '')), '\([^)]*\)|\.', ' ', 'g'), '\s+', ' ', 'g'));
$$;
revoke all on function public.norm_name(text) from public, anon, authenticated;

-- For each written name: the staff emails it could mean (the best kind of match only), all names in one pass.
-- Order of preference: exact full name; same first and last name (middle ignored); first name alone; close spelling.
create or replace function public.resolve_names(p_names text[]) returns table (said text, emails text[])
language sql stable security definer set search_path = '' as $$
  with q as materialized (
    select said, n, split_part(n, ' ', 1) as first, regexp_replace(n, '^.* ', '') as last, position(' ' in n) > 0 as has_last
      from (select u as said, public.norm_name(u) as n from unnest(p_names) as u group by u) x where n <> ''
  ),
  p as materialized (
    select email, n, split_part(n, ' ', 1) as first, regexp_replace(n, '^.* ', '') as last
      from (select s.email, public.norm_name(s.full_name) as n from public.staff s where s.active) x where n <> ''
  ),
  c as (
    select q.said, p.email, case
        when p.n = q.n then 1
        when q.has_last and p.first = q.first and p.last = q.last then 2
        when not q.has_last and p.first = q.first then 3
        when q.has_last
             and (p.first = q.first or (length(q.first) >= 5 and extensions.levenshtein(p.first, q.first) <= 1))
             and length(q.last) >= 4 and extensions.levenshtein(p.last, q.last) <= case when length(q.last) >= 8 then 2 else 1 end then 4
        when not q.has_last and length(q.first) >= 5 and extensions.levenshtein(p.first, q.first) <= 1 then 5
      end as rank
    from q cross join p
  ),
  r as (select said, email, rank, min(rank) over (partition by said) as top from c where rank is not null)
  select said, array_agg(email) from r where rank = top group by said;
$$;
revoke all on function public.resolve_names(text[]) from public, anon, authenticated;

-- When several people fit (two Beths), the one who attended the meeting wins; if that is not exactly one: nobody.
create or replace function public.pick_name(p_emails text[], p_attendees text[]) returns text
language sql immutable as $$
  select case
    when cardinality(p_emails) = 1 then p_emails[1]
    else (select case when count(*) = 1 then min(e) end from unnest(p_emails) as e where e = any (p_attendees))
  end;
$$;
revoke all on function public.pick_name(text[], text[]) from public, anon, authenticated;

-- The staff email one written name refers to, or NULL when it is nobody or could be more than one person.
create or replace function public.match_staff_name(p_name text, p_attendees text[] default '{}') returns text
language sql stable security definer set search_path = '' as $$
  select public.pick_name(r.emails, p_attendees) from public.resolve_names(array[p_name]) r;
$$;
revoke all on function public.match_staff_name(text, text[]) from public, anon, authenticated;

-- The owner field can hold several people ("Ian Yates and Beth").
create or replace function public.owner_parts(p_owner text) returns setof text
language sql immutable as $$
  select btrim(part) from regexp_split_to_table(coalesce(p_owner, ''), '\s*(?:,|/|&|\+|;|\yand\y)\s*', 'i') as part where btrim(part) <> '';
$$;
revoke all on function public.owner_parts(text) from public, anon, authenticated;

create or replace function public.owner_includes(p_owner text, p_email text, p_attendees text[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.owner_parts(p_owner) as part where public.match_staff_name(part, p_attendees) = p_email);
$$;
revoke all on function public.owner_includes(text, text, text[]) from public, anon, authenticated;

-- A real date from the free-text due field, only when it is unambiguous. Used when the worker sent no due_date.
create or replace function public.parse_due(p_due text, p_meeting timestamptz) returns date
language plpgsql stable set search_path = '' as $$
declare
  t text := btrim(lower(coalesce(p_due, '')));
  base date := (p_meeting at time zone 'America/New_York')::date;
  m text[];
  mo int; d int; y int; r date;
begin
  if t = '' or t ~ '\y(after|if|mid|early|late|next)\y' then return null; end if;
  m := regexp_match(t, '\y(20[0-9]{2})-([0-9]{2})-([0-9]{2})\y');
  if m is not null then
    begin return make_date(m[1]::int, m[2]::int, m[3]::int); exception when others then return null; end;
  end if;
  m := regexp_match(t, '\y(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? +([0-9]{1,2})(?:st|nd|rd|th)?\y(?:,? *(20[0-9]{2}))?');
  if m is not null then
    mo := array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], m[1]);
    d := m[2]::int;
    y := coalesce(m[3]::int, extract(year from base)::int);
    begin
      r := make_date(y, mo, d);
      if m[3] is null and r < base - 60 then r := make_date(y + 1, mo, d); end if;    -- "January 2" said in December
    exception when others then return null; end;
    return r;
  end if;
  if t ~ '^(by |before )?(end of day |later )?(today|tonight|this (morning|afternoon|evening))\y' or t ~ '^end of (the )?day( today)?$' then return base; end if;
  if t ~ '^(by |before )?tomorrow( morning| afternoon)?$' then return base + 1; end if;
  m := regexp_match(t, '^(?:by |before |on |due )?(?:this )?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)(?: morning| afternoon)?$');
  if m is not null then
    d := array_position(array['monday','tuesday','wednesday','thursday','friday','saturday','sunday'], m[1]);
    return base + ((d - extract(isodow from base)::int + 7) % 7);
  end if;
  return null;
end;
$$;
revoke all on function public.parse_due(text, timestamptz) from public, anon, authenticated;

-- 4. My action items -------------------------------------------------------------------------------------------------
-- A meeting the worker has written to meeting_action_items is answered from that table (assignee_emails decides).
-- Older meetings fall back to the names in the notes: you are the owner, or the task names you (phase3k's rule).
-- Only the single lines that are yours are returned, never the rest of a meeting.
create or replace function public.my_action_items()
returns table (meeting_key text, idx integer, title text, ended_at timestamptz, task text, owner text, due text, due_date date,
               attended boolean, owner_is_me boolean, resolved boolean, resolved_by text, resolved_at timestamptz)
language sql stable security definer set search_path = '' as $$
  with me as materialized (
    select s.email, public.my_name_regex() as re
      from public.staff s where s.active and s.email = lower(coalesce(auth.jwt() ->> 'email', ''))
  ),
  covered as materialized (select distinct a.meeting_key from public.meeting_action_items a),
  lines as materialized (
    select a.meeting_key, a.idx, a.meeting_title as title, a.meeting_start as ended_at, a.task, nullif(a.owner_name, '') as owner,
           nullif(a.due, '') as due, a.due_date, coalesce(me.email = any (m.attendee_emails), false) as attended,
           coalesce(m.attendee_emails, a.assignee_emails) as people, true as listed
      from me
      join public.meeting_action_items a on me.email = any (a.assignee_emails)
      left join public.meeting_notes m on m.key = a.meeting_key
    union all
    select m.key, (x.ord - 1)::integer, m.title, m.ended_at, x.v ->> 'task', nullif(x.v ->> 'owner', ''),
           nullif(x.v ->> 'due', ''), null::date, me.email = any (m.attendee_emails), m.attendee_emails, false
      from me
      cross join public.meeting_notes m
      cross join lateral jsonb_array_elements(coalesce(m.recap -> 'action_items', '[]'::jsonb)) with ordinality as x(v, ord)
     where not exists (select 1 from covered c where c.meeting_key = m.key)
  ),
  parts as materialized (select l.meeting_key, l.idx, l.people, part from lines l cross join lateral public.owner_parts(l.owner) as part),
  names as materialized (select * from public.resolve_names((select array_agg(distinct part) from parts))),
  owned as (
    select distinct p.meeting_key, p.idx from parts p join names n on n.said = p.part cross join me
     where public.pick_name(n.emails, p.people) = me.email
  ),
  items as (
    select l.*, o.idx is not null as owner_is_me
      from lines l
      cross join me
      left join owned o on o.meeting_key = l.meeting_key and o.idx = l.idx
     where l.listed or o.idx is not null or coalesce(l.task, '') ~* me.re
  )
  select i.meeting_key, i.idx, i.title, i.ended_at, i.task, i.owner, i.due, coalesce(i.due_date, public.parse_due(i.due, i.ended_at)),
         i.attended, i.owner_is_me, coalesce(st.resolved, false), st.resolved_by, st.resolved_at
    from items i
    left join public.meeting_item_status st on st.meeting_key = i.meeting_key and st.kind = 'action' and st.idx = i.idx
   where public.is_staff()
   order by i.ended_at desc, i.meeting_key, i.idx;
$$;
revoke all on function public.my_action_items() from public, anon;
grant execute on function public.my_action_items() to authenticated;

-- 5. phase3k's two functions now follow the same rule (the page that is live today keeps working) --------------------
create or replace function public.meeting_items_about_me()
returns table (meeting_key text, title text, ended_at timestamptz, kind text, idx integer,
               task text, owner text, due text, outside boolean,
               resolved boolean, resolved_by text, resolved_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select i.meeting_key, i.title, i.ended_at, 'action'::text, i.idx, i.task, i.owner, i.due, not i.attended,
         i.resolved, i.resolved_by, i.resolved_at
    from public.my_action_items() i;
$$;
revoke all on function public.meeting_items_about_me() from public, anon;
grant execute on function public.meeting_items_about_me() to authenticated;

create or replace function public.set_meeting_item_about_me(p_key text, p_idx integer, p_resolved boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.my_action_items() i where i.meeting_key = p_key and i.idx = p_idx) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  insert into public.meeting_item_status (meeting_key, kind, idx, resolved) values (p_key, 'action', p_idx, p_resolved)
  on conflict (meeting_key, kind, idx) do update set resolved = excluded.resolved;
end;
$$;
revoke all on function public.set_meeting_item_about_me(text, integer, boolean) from public, anon;
grant execute on function public.set_meeting_item_about_me(text, integer, boolean) to authenticated;
