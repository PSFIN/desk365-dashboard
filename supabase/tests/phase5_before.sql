-- Part of run_phase5.sh. BEFORE phase5: remember which action-item lines the current rule gives the five people who own
-- the most, so the new rule can be compared with it on real data (counts only; rolled back).
create temp table t_people on commit drop as
  select email, full_name from public.staff s
   where s.active
   order by (select count(*) from public.meeting_notes m, jsonb_array_elements(coalesce(m.recap -> 'action_items', '[]')) a
              where lower(regexp_replace(a ->> 'owner', '\s+', ' ', 'g')) = lower(regexp_replace(s.full_name, '\s+', ' ', 'g'))) desc
   limit 5;
create temp table t_old (email text, meeting_key text, idx int);
do $$
declare p record;
begin
  for p in select email from t_people loop
    perform set_config('request.jwt.claims', json_build_object('email', p.email, 'role', 'authenticated')::text, true);
    insert into t_old select p.email, meeting_key, idx from public.meeting_items_about_me();
  end loop;
end $$;
