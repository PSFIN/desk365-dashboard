-- Phase 3i: "Assigned to me" counts every status (Open, Pending, Resolved, Closed). Applied to `gulfcoast-tickets`. Safe to re-run.
-- Adds 'mine_all' to ticket_view_counts(); 'mine' stays the Open + Pending count (used by the dashboard card).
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
    'unassigned', (select count(*) from t where status in ('Open', 'Pending') and assigned_to is null),
    'urgent',     (select count(*) from t where status in ('Open', 'Pending') and priority >= 10),
    'trash',      (select count(*) from public.trashed_tickets),
    'cats',       (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb)
                     from (select category as c, count(*) as n from t where status in ('Open', 'Pending') and category is not null group by category) x)
  );
$$;
revoke all on function public.ticket_view_counts() from public, anon;
grant execute on function public.ticket_view_counts() to authenticated;
