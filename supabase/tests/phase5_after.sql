-- Part of run_phase5.sh. AFTER phase5, before the made-up data: compare old and new results and time my_day().
create temp table t_compare (person text, old_items int, new_items int, gained int, lost int, my_day_ms int);
do $$
declare p record; started timestamptz; took int;
begin
  for p in select email, full_name from t_people loop
    perform set_config('request.jwt.claims', json_build_object('email', p.email, 'role', 'authenticated')::text, true);
    create temp table t_new on commit drop as select meeting_key, idx from public.my_action_items();
    started := clock_timestamp();
    set local role authenticated;
    perform public.my_day();
    reset role;
    took := (extract(epoch from clock_timestamp() - started) * 1000)::int;
    insert into t_compare
    select p.full_name,
           (select count(*) from t_old o where o.email = p.email),
           (select count(*) from t_new),
           (select count(*) from t_new n where not exists (select 1 from t_old o where o.email = p.email and o.meeting_key = n.meeting_key and o.idx = n.idx)),
           (select count(*) from t_old o where o.email = p.email and not exists (select 1 from t_new n where n.meeting_key = o.meeting_key and n.idx = o.idx)),
           took;
    drop table t_new;
  end loop;
end $$;
