-- Phase 3k: action items that NAME you, from meetings you did not attend.
-- Applied to the `gulfcoast-tickets` Supabase project. Safe to re-run. Needs phase1b + phase3g first.
--
-- Why: meeting_notes is readable only by the people who attended (phase1b, deliberately no admin override). So an item
-- like "Follow up with Shinod on ..." (owner Beth) in a meeting Shinod was not invited to is invisible to him.
--
-- What this adds, and what it does NOT:
--   * meeting_items_about_me() returns ONLY the individual action-item lines (task, owner, due) that name the caller,
--     plus the meeting title and date for context. It never returns the summary, decisions, topics, open questions,
--     speakers, attendee list or any other item of that meeting. meeting_notes itself stays attendee-only.
--   * "Names the caller" = the item's owner or its task text contains the caller's full name, or the caller's FIRST name
--     when no other active staff member shares that first name (so "Beth" / "Matthew" / "Jim" are never guessed).
--   * set_meeting_item_about_me() lets the named person tick such an item resolved / re-open it. The status trigger
--     still records who and when.
--   * The caller must be an active staff member. Nobody can ask about anybody else: the name comes from their own login.

-- Escape regex metacharacters in a name.
create or replace function public.re_escape(p text) returns text
language sql immutable set search_path = '' as $$
  select regexp_replace(coalesce(p, ''), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g');
$$;
revoke all on function public.re_escape(text) from public, anon, authenticated;

-- The regex that finds the caller in an item: full name (any spacing) or an unambiguous first name.
create or replace function public.my_name_regex() returns text
language sql stable security definer set search_path = '' as $$
  with me as (
    select btrim(regexp_replace(s.full_name, '\s+', ' ', 'g')) as full_name
    from public.staff s
    where s.active and s.email = lower(coalesce(auth.jwt() ->> 'email', ''))
  ),
  parts as (
    select full_name, split_part(full_name, ' ', 1) as first from me where full_name <> ''
  )
  select case
    when p.full_name = '' then null
    when position(' ' in p.full_name) = 0 then '\m' || public.re_escape(p.full_name) || '\M'
    when (select count(*) from public.staff o
            where o.active and lower(split_part(btrim(regexp_replace(o.full_name, '\s+', ' ', 'g')), ' ', 1)) = lower(p.first)) = 1
      then '\m(' || replace(public.re_escape(p.full_name), ' ', '\s+') || '|' || public.re_escape(p.first) || ')\M'
    else '\m' || replace(public.re_escape(p.full_name), ' ', '\s+') || '\M'
  end
  from parts p;
$$;
revoke all on function public.my_name_regex() from public, anon;
grant execute on function public.my_name_regex() to authenticated;

-- The items. outside = true when the caller was NOT an attendee (those are the ones they could not see before).
create or replace function public.meeting_items_about_me()
returns table (meeting_key text, title text, ended_at timestamptz, kind text, idx integer,
               task text, owner text, due text, outside boolean,
               resolved boolean, resolved_by text, resolved_at timestamptz)
language sql stable security definer set search_path = '' as $$
  with rx as (select public.my_name_regex() as re, lower(coalesce(auth.jwt() ->> 'email', '')) as email)
  select m.key, m.title, m.ended_at, 'action'::text, (a.ord - 1)::integer,
         a.v ->> 'task', nullif(a.v ->> 'owner', ''), nullif(a.v ->> 'due', ''),
         not (rx.email = any (m.attendee_emails)),
         coalesce(st.resolved, false), st.resolved_by, st.resolved_at
  from rx
  cross join public.meeting_notes m
  cross join lateral jsonb_array_elements(coalesce(m.recap -> 'action_items', '[]'::jsonb)) with ordinality as a(v, ord)
  left join public.meeting_item_status st on st.meeting_key = m.key and st.kind = 'action' and st.idx = a.ord - 1
  where public.is_staff()
    and rx.re is not null
    and (coalesce(a.v ->> 'owner', '') || ' ' || coalesce(a.v ->> 'task', '')) ~* rx.re
  order by m.ended_at desc, a.ord;
$$;
revoke all on function public.meeting_items_about_me() from public, anon;
grant execute on function public.meeting_items_about_me() to authenticated;

-- Tick / re-open one of those items. Only works for an item that names the caller (or a meeting they attended).
create or replace function public.set_meeting_item_about_me(p_key text, p_idx integer, p_resolved boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  re text := public.my_name_regex();
  mine boolean;
begin
  if not public.is_staff() or re is null then raise exception 'not allowed' using errcode = '42501'; end if;
  select exists (
    select 1 from public.meeting_notes m
    cross join lateral jsonb_array_elements(coalesce(m.recap -> 'action_items', '[]'::jsonb)) with ordinality as a(v, ord)
    where m.key = p_key and a.ord - 1 = p_idx
      and (coalesce(a.v ->> 'owner', '') || ' ' || coalesce(a.v ->> 'task', '')) ~* re
  ) into mine;
  if not mine then raise exception 'not allowed' using errcode = '42501'; end if;
  insert into public.meeting_item_status (meeting_key, kind, idx, resolved) values (p_key, 'action', p_idx, p_resolved)
  on conflict (meeting_key, kind, idx) do update set resolved = excluded.resolved;
end;
$$;
revoke all on function public.set_meeting_item_about_me(text, integer, boolean) from public, anon;
grant execute on function public.set_meeting_item_about_me(text, integer, boolean) to authenticated;
