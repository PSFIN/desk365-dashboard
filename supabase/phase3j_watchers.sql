-- Phase 3j: Watching. Applied to `gulfcoast-tickets`. Safe to re-run.
--
-- Anyone on staff can watch any ticket they can see (Desk365 archive copy or made here) and stop watching it again.
-- Watchers are kept by ticket number in their own table, so they survive the Desk365 sync and the cut-over.
-- Desk365's own watcher lists are copied in: everything that exists today, and (while Desk365 is still in use) anyone
-- newly added there. Removing someone in Desk365 is not mirrored; people stop watching here.
-- You can add or remove only yourself. Human Resources tickets stay hidden from people who can't see them.

-- 1. Who watches what ------------------------------------------------------------------------------------------------
create table if not exists public.ticket_watchers (
  ticket_number bigint not null,
  email         text   not null,
  added_by      text   not null default '',
  added_at      timestamptz not null default now(),
  primary key (ticket_number, email)
);
create index if not exists ticket_watchers_email_idx on public.ticket_watchers (email);

alter table public.ticket_watchers enable row level security;

drop policy if exists ticket_watchers_select on public.ticket_watchers;
create policy ticket_watchers_select on public.ticket_watchers for select to authenticated
  using (public.is_staff() and exists (select 1 from public.all_tickets_raw r where r.ticket_number = ticket_watchers.ticket_number));

drop policy if exists ticket_watchers_insert on public.ticket_watchers;
create policy ticket_watchers_insert on public.ticket_watchers for insert to authenticated
  with check (public.is_staff()
              and email = lower(coalesce(auth.jwt() ->> 'email', ''))
              and exists (select 1 from public.all_tickets_raw r where r.ticket_number = ticket_watchers.ticket_number));

drop policy if exists ticket_watchers_delete on public.ticket_watchers;
create policy ticket_watchers_delete on public.ticket_watchers for delete to authenticated
  using (public.is_staff() and email = lower(coalesce(auth.jwt() ->> 'email', '')));

grant select, insert, delete on public.ticket_watchers to authenticated;
grant all on public.ticket_watchers to service_role;
revoke all on public.ticket_watchers from anon;

-- 2. One call from the page each -------------------------------------------------------------------------------------
create or replace function public.watch_ticket(p_n bigint) returns void
language sql set search_path = '' as $$
  insert into public.ticket_watchers (ticket_number, email, added_by)
  values (p_n, lower(coalesce(auth.jwt() ->> 'email', '')), lower(coalesce(auth.jwt() ->> 'email', '')))
  on conflict do nothing;
$$;
revoke all on function public.watch_ticket(bigint) from public, anon;
grant execute on function public.watch_ticket(bigint) to authenticated;

create or replace function public.unwatch_ticket(p_n bigint) returns void
language sql set search_path = '' as $$
  delete from public.ticket_watchers
   where ticket_number = p_n and email = lower(coalesce(auth.jwt() ->> 'email', ''));
$$;
revoke all on function public.unwatch_ticket(bigint) from public, anon;
grant execute on function public.unwatch_ticket(bigint) to authenticated;

-- 3. Copy Desk365's watcher lists (today's, then newly added ones) ----------------------------------------------------
insert into public.ticket_watchers (ticket_number, email, added_by)
select d.ticket_number::bigint, lower(w), 'desk365'
  from public.desk365_tickets d, jsonb_array_elements_text(d.watchers) w
 where jsonb_typeof(d.watchers) = 'array' and w like '%@%'
on conflict do nothing;

create or replace function public.copy_desk365_watchers() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if jsonb_typeof(new.watchers) = 'array' then
    insert into public.ticket_watchers (ticket_number, email, added_by)
    select new.ticket_number::bigint, lower(w), 'desk365'
      from jsonb_array_elements_text(new.watchers) w
     where w like '%@%'
       and (tg_op = 'INSERT' or jsonb_typeof(old.watchers) is distinct from 'array' or not (old.watchers ? w))
    on conflict do nothing;
  end if;
  return null;
end;
$$;
revoke all on function public.copy_desk365_watchers() from public, anon, authenticated;
drop trigger if exists desk365_watchers_copy on public.desk365_tickets;
create trigger desk365_watchers_copy after insert or update of watchers on public.desk365_tickets
  for each row execute function public.copy_desk365_watchers();

-- 4. The list of tickets I watch (same columns as all_tickets; trashed tickets stay hidden) ----------------------------
drop view if exists public.watched_tickets;
create view public.watched_tickets with (security_invoker = true) as
  select a.*
    from public.all_tickets a
    join public.ticket_watchers w
      on w.ticket_number = a.ticket_number and w.email = lower(coalesce(auth.jwt() ->> 'email', ''));
grant select on public.watched_tickets to authenticated;
revoke all on public.watched_tickets from anon;

-- 5. Count for the side panel ------------------------------------------------------------------------------------------
create or replace function public.ticket_view_counts() returns jsonb
language sql stable set search_path = '' as $$
  with t as (select status, priority, assigned_to, category from public.all_tickets)
  select jsonb_build_object(
    'all',        (select count(*) from t),
    'active',     (select count(*) from t where status in ('Open', 'Pending')),
    'open',       (select count(*) from t where status = 'Open'),
    'pending',    (select count(*) from t where status = 'Pending'),
    'resolved',   (select count(*) from t where status = 'Resolved'),
    'closed',     (select count(*) from t where status = 'Closed'),
    'mine',       (select count(*) from t where status in ('Open', 'Pending') and assigned_to = lower(coalesce(auth.jwt() ->> 'email', ''))),
    'mine_all',   (select count(*) from t where assigned_to = lower(coalesce(auth.jwt() ->> 'email', ''))),
    'watching',   (select count(*) from public.watched_tickets),
    'unassigned', (select count(*) from t where status in ('Open', 'Pending') and assigned_to is null),
    'urgent',     (select count(*) from t where status in ('Open', 'Pending') and priority >= 10),
    'trash',      (select count(*) from public.trashed_tickets),
    'cats',       (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb)
                     from (select category as c, count(*) as n from t where status in ('Open', 'Pending') and category is not null group by category) x)
  );
$$;
revoke all on function public.ticket_view_counts() from public, anon;
grant execute on function public.ticket_view_counts() to authenticated;
