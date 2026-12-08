-- Phase 5b: the "My day" home page. For `gulfcoast-tickets`. Safe to re-run. Needs phase3j and phase5a first.
-- (Re-running phase3g or phase3h afterwards would drop the due_date column again: run this file after them.)
--   * all_tickets / all_tickets_raw / watched_tickets gain due_date (added as the last column).
--   * my_day() returns everything on the page in one call. SECURITY INVOKER: ticket and meeting row-level security apply.

create or replace view public.all_tickets_raw with (security_invoker = true) as
  select ticket_number::bigint as ticket_number, subject, status, priority, assigned_to, category,
         contact_name, contact_email,
         created_on at time zone 'UTC' as created_on, updated_on at time zone 'UTC' as updated_on,
         resolved_on at time zone 'UTC' as resolved_on, closed_on at time zone 'UTC' as closed_on,
         'desk365'::text as origin,
         due_date at time zone 'UTC' as due_date
    from public.desk365_tickets
   where not (ticket_number::bigint = any ((select public.native_ticket_numbers())::bigint[]))
  union all
  select ticket_number, subject, status, priority, assigned_to, category,
         contact_name, contact_email, created_on, updated_on, resolved_on, closed_on, 'native'::text, due_date
    from public.tickets;

create or replace view public.all_tickets with (security_invoker = true) as
  select * from public.all_tickets_raw
   where not (ticket_number = any ((select public.trashed_ticket_numbers())::bigint[]));

create or replace view public.watched_tickets with (security_invoker = true) as
  select a.*
    from public.all_tickets a
    join public.ticket_watchers w
      on w.ticket_number = a.ticket_number and w.email = lower(coalesce(auth.jwt() ->> 'email', ''));

-- The ticket numbers the caller watches. Only their own; which of those tickets they may see is still decided by
-- row-level security on the ticket tables. (Reading ticket_watchers directly checks every row the slow way.)
create or replace function public.my_watched_numbers() returns bigint[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(w.ticket_number), '{}'::bigint[]) from public.ticket_watchers w
   where public.is_staff() and w.email = lower(coalesce(auth.jwt() ->> 'email', ''));
$$;
revoke all on function public.my_watched_numbers() from public, anon;
grant execute on function public.my_watched_numbers() to authenticated;

-- "Open" below means Open or Pending: the only statuses that are neither Resolved nor Closed (and it uses the index).
create or replace function public.my_day() returns jsonb
language sql stable set search_path = '' as $$
  with me as materialized (select lower(coalesce(auth.jwt() ->> 'email', '')) as email),
  clock as (
    select now() as now,
           (date_trunc('day', now() at time zone 'America/New_York') + interval '1 day') at time zone 'America/New_York' as day_end,
           date_trunc('week', now() at time zone 'America/New_York')::date as week_start
  ),
  mine as materialized (
    select t.ticket_number as n, t.subject, t.status, t.priority, t.updated_on, t.due_date
      from public.all_tickets t, me
     where t.assigned_to = me.email and t.status in ('Open', 'Pending')
  ),
  watching as materialized (
    select t.ticket_number as n, t.subject, t.status, t.priority, t.updated_on, t.assigned_to
      from public.all_tickets t, me
     where t.status in ('Open', 'Pending') and t.assigned_to is distinct from me.email
       and t.ticket_number = any ((select public.my_watched_numbers())::bigint[])
  ),
  items as materialized (select * from public.my_action_items()),
  overdue as (select n, subject, due_date from mine, clock where due_date < clock.now),
  attention as (
    select 1 as grp, extract(epoch from due_date) as ord,
           jsonb_build_object('type', 'overdue', 'n', n, 'subject', subject, 'when', due_date) as row from overdue
    union all
    select 2, -extract(epoch from m.updated_on),
           jsonb_build_object('type', 'high', 'n', m.n, 'subject', m.subject, 'priority', m.priority, 'when', m.updated_on)
      from mine m where m.priority >= 10 and not exists (select 1 from overdue o where o.n = m.n)
    union all
    select 3, extract(epoch from i.due_date::timestamp),
           jsonb_build_object('type', 'item', 'key', i.meeting_key, 'idx', i.idx, 'subject', i.task, 'title', i.title, 'due_date', i.due_date, 'attended', i.attended)
      from items i, clock where not i.resolved and i.due_date between clock.week_start and clock.week_start + 6
  )
  select jsonb_build_object(
    'counts', jsonb_build_object(
        'mine',     (select count(*) from mine),
        'due',      (select count(*) from mine, clock where mine.due_date < clock.day_end),
        'items',    (select count(*) from items where not resolved),
        'watching', (select count(*) from watching)),
    'attention', (select coalesce(jsonb_agg(row order by grp, ord), '[]'::jsonb)
                    from (select * from attention order by grp, ord limit 5) a),
    'tickets', (select coalesce(jsonb_agg(to_jsonb(x) order by x.updated_on desc nulls last), '[]'::jsonb)
                  from (select * from mine order by updated_on desc nulls last, n desc limit 6) x),
    'watching', (select coalesce(jsonb_agg(to_jsonb(x) order by x.updated_on desc nulls last), '[]'::jsonb)
                  from (select w.n, w.subject, w.status, w.updated_on, w.assigned_to, s.full_name as assignee
                          from watching w left join public.staff_directory() s on s.email = w.assigned_to
                         order by w.updated_on desc nulls last, w.n desc limit 5) x),
    'items_open', (select coalesce(jsonb_agg(to_jsonb(x) order by x.ended_at desc, x.meeting_key, x.idx), '[]'::jsonb)
                     from (select * from items where not resolved order by ended_at desc, meeting_key, idx limit 8) x),
    'items_done', (select coalesce(jsonb_agg(to_jsonb(x) order by x.resolved_at desc nulls last), '[]'::jsonb)
                     from (select * from items where resolved order by resolved_at desc nulls last limit 8) x),
    'done_total', (select count(*) from items where resolved),
    'meetings', (select coalesce(jsonb_agg(to_jsonb(x) order by x.ended_at desc), '[]'::jsonb)
                   from (select m.key, m.title, m.ended_at from public.meeting_notes m order by m.ended_at desc limit 5) x),
    'team', case when public.is_staff_admin() then (
              select coalesce(jsonb_agg(jsonb_build_object('email', x.assigned_to, 'name', s.full_name, 'n', x.n) order by x.n desc), '[]'::jsonb)
                from (select assigned_to, count(*) as n from public.all_tickets
                       where status in ('Open', 'Pending') group by assigned_to order by n desc limit 8) x
                left join public.staff_directory() s on s.email = x.assigned_to)
            end
  )
  where public.is_staff();
$$;
revoke all on function public.my_day() from public, anon;
grant execute on function public.my_day() to authenticated;
