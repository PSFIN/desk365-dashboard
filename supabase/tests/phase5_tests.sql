-- Tests for phase5a + phase5b. Run with supabase/tests/run_phase5.sh: it applies both files and these tests in ONE
-- transaction that ends in a deliberate error, so nothing is kept. All people and meetings here are made up.

create temp table t_res (n serial, name text, ok boolean, info text);
grant all on t_res to authenticated, anon;
grant usage on sequence t_res_n_seq to authenticated, anon;

create function pg_temp.ok(p_name text, p_ok boolean, p_info text default null) returns void language sql as
  $$ insert into t_res (name, ok, info) values (p_name, coalesce(p_ok, false), p_info) $$;
-- true when running the statement is refused (permission / row-level security)
create function pg_temp.refused(p_sql text) returns boolean language plpgsql as
  $$ begin execute p_sql; return false; exception when insufficient_privilege then return true; end $$;
create function pg_temp.be(p_email text) returns void language sql as
  $$ select set_config('request.jwt.claims', json_build_object('email', p_email, 'role', 'authenticated')::text, true) $$;

-- Only made-up staff are active during the tests (rolled back afterwards).
update public.staff set active = false;
insert into public.staff (email, full_name) values
  ('beth.evans@test.invalid', 'Beth Evans'), ('beth.vandroff@test.invalid', 'Beth Vandroff'),
  ('ian.yates@test.invalid', 'Ian  Yates'), ('jim.brown@test.invalid', 'Jim Brown'), ('jim.grisham@test.invalid', 'Jim Grisham'),
  ('michelle@test.invalid', 'Michelle M. McCartney'), ('shinod@test.invalid', 'Shinod Vengaloor'), ('heather@test.invalid', 'Heather McNamara'),
  ('iwan@test.invalid', 'Iwan Yardley'), ('erin@test.invalid', 'Erin Bucklow'), ('norma@test.invalid', 'Norma Quill');
insert into public.staff (email, full_name, is_admin) values ('adam@test.invalid', 'Adam Penrose', true);

-- 1. Name matching ---------------------------------------------------------------------------------------------------
do $$
declare r record;
begin
  for r in select * from (values
    ('Beth', '{beth.evans@test.invalid}'::text[], 'beth.evans@test.invalid'),
    ('Beth', '{beth.evans@test.invalid,beth.vandroff@test.invalid}', null),
    ('Beth', '{}', null),
    ('Beth Evans', '{beth.vandroff@test.invalid}', 'beth.evans@test.invalid'),
    ('Beth Vandroff', '{beth.evans@test.invalid}', 'beth.vandroff@test.invalid'),
    ('Beth Evens', '{}', 'beth.evans@test.invalid'),
    ('Beth Smith', '{beth.evans@test.invalid}', null),
    ('Ian Yates', '{}', 'ian.yates@test.invalid'),
    ('  ian   YATES ', '{}', 'ian.yates@test.invalid'),
    ('Ian', '{}', 'ian.yates@test.invalid'),
    ('Jim Grisham', '{}', 'jim.grisham@test.invalid'),
    ('Jim Brown', '{jim.grisham@test.invalid}', 'jim.brown@test.invalid'),
    ('Jim', '{}', null),
    ('Tim Brown', '{}', null),
    ('Michelle McCartney', '{}', 'michelle@test.invalid'),
    ('Shinodh', '{}', 'shinod@test.invalid'),
    ('Shinod Vengalur', '{}', 'shinod@test.invalid'),
    ('Heather (vendor side)', '{}', 'heather@test.invalid'),
    ('Team', '{}', null),
    ('', '{}', null)
  ) as v(said, attendees, want)
  loop
    perform pg_temp.ok(format('name "%s" with %s attendee(s)', r.said, cardinality(r.attendees)),
      public.match_staff_name(r.said, r.attendees) is not distinct from r.want,
      coalesce(public.match_staff_name(r.said, r.attendees), 'nobody'));
  end loop;
  perform pg_temp.ok('two owners: "Ian Yates and Beth" includes Beth Evans', public.owner_includes('Ian Yates and Beth', 'beth.evans@test.invalid', '{beth.evans@test.invalid}'));
  perform pg_temp.ok('two owners: "Ian Yates / Beth Vandroff" excludes Beth Evans', not public.owner_includes('Ian Yates / Beth Vandroff', 'beth.evans@test.invalid', '{beth.evans@test.invalid}'));

  for r in select * from (values
    ('Friday', '2026-12-08', '2026-12-11'), ('by Tuesday', '2026-12-08', '2026-12-08'), ('Before January 2', '2026-12-04', '2027-01-02'),
    ('Today (Dec 4)', '2026-12-04', '2026-12-04'), ('End of day today (November 23)', '2026-11-23', '2026-11-23'), ('2026-12-31', '2026-12-04', '2026-12-31'),
    ('Tomorrow', '2026-12-08', '2026-12-09'), ('Later today', '2026-12-08', '2026-12-08'),
    ('After the 23rd', '2026-12-08', null), ('Next CDD meeting', '2026-12-08', null), ('Mid-December to early January', '2026-12-08', null),
    ('Before the HOA meeting on the 15th', '2026-12-08', null), ('February 30', '2026-12-08', null), ('Going forward', '2026-12-08', null)
  ) as v(said, met, want)
  loop
    perform pg_temp.ok(format('due "%s"', r.said), public.parse_due(r.said, (r.met || ' 15:00+00')::timestamptz) is not distinct from r.want::date,
      coalesce(public.parse_due(r.said, (r.met || ' 15:00+00')::timestamptz)::text, 'no date'));
  end loop;
end $$;

-- 2. Test meetings and tickets -----------------------------------------------------------------------------------------
insert into public.meeting_notes (key, title, ended_at, recap, attendee_emails) values
  ('zz-test-1', 'Private planning', now() - interval '1 day',
   '{"summary":"secret","action_items":[{"task":"Send the report","owner":"Erin Bucklow"},{"task":"Check the keys","owner":"Iwan Yardley"}]}', '{erin@test.invalid}'),
  ('zz-test-2', 'Older meeting', now() - interval '3 days',
   '{"summary":"secret","action_items":[{"task":"Order batteries","owner":"Iwan Yardley"},{"task":"Book the room","owner":"Erin Bucklow"},{"task":"Follow up with Iwan on the gate","owner":"Erin"},{"task":"Unrelated","owner":"Someone Else"}]}', '{erin@test.invalid}');
insert into public.meeting_action_items (id, meeting_key, meeting_title, meeting_start, task, due, due_date, owner_name, assignee_emails) values
  ('zz-test-1#0', 'zz-test-1', 'Private planning', now() - interval '1 day', 'Send the report', null, null, 'Erin Bucklow', '{erin@test.invalid}'),
  ('zz-test-1#1', 'zz-test-1', 'Private planning', now() - interval '1 day', 'Check the keys', 'today', (now() at time zone 'America/New_York')::date, 'Iwan Yardley', '{IWAN@test.invalid,gone@test.invalid}');

insert into public.desk365_tickets (ticket_number, subject, status, priority, assigned_to, created_on, updated_on, due_date, category, raw) values
  (990001, 'Test overdue', 'Open', 1, 'iwan@test.invalid', now() at time zone 'UTC', now() at time zone 'UTC', (now() - interval '2 days') at time zone 'UTC', 'Maintenance', '{}'),
  (990002, 'Test high', 'Open', 10, 'iwan@test.invalid', now() at time zone 'UTC', now() at time zone 'UTC', (now() + interval '10 days') at time zone 'UTC', 'Maintenance', '{}'),
  (990003, 'Test closed', 'Closed', 20, 'iwan@test.invalid', now() at time zone 'UTC', now() at time zone 'UTC', (now() - interval '9 days') at time zone 'UTC', 'Maintenance', '{}'),
  (990004, 'Test watched', 'Open', 5, 'erin@test.invalid', now() at time zone 'UTC', now() at time zone 'UTC', null, 'Maintenance', '{}');
insert into public.ticket_watchers (ticket_number, email, added_by) values (990004, 'iwan@test.invalid', 'test'), (990002, 'iwan@test.invalid', 'test');

do $$ begin
  perform pg_temp.ok('assignee emails are stored lower-case', (select assignee_emails @> '{iwan@test.invalid}' from public.meeting_action_items where id = 'zz-test-1#1'));
  perform pg_temp.ok('item number is read from the id', (select idx = 1 from public.meeting_action_items where id = 'zz-test-1#1'));
end $$;

-- 3. The assignee who did NOT attend ----------------------------------------------------------------------------------
set local role authenticated;
do $$
declare d jsonb; k text; n int;
begin
  perform pg_temp.be('iwan@test.invalid');
  select string_agg(id, ',') into k from public.meeting_action_items;
  perform pg_temp.ok('(a) non-attendee assignee sees only their own row', k = 'zz-test-1#1', k);
  perform pg_temp.ok('(b) ... and still cannot read the meeting', not exists (select 1 from public.meeting_notes where key like 'zz-test%'));

  select string_agg(meeting_key || '#' || idx || case when attended then '+att' else '' end || case when owner_is_me then '+owner' else '' end, ',' order by meeting_key, idx)
    into k from public.my_action_items() where meeting_key like 'zz-test%';
  perform pg_temp.ok('my items: table row, owner in older meeting, and a task that names me', k = 'zz-test-1#1+owner,zz-test-2#0+owner,zz-test-2#2', k);
  perform pg_temp.ok('the old function returns the same lines', (select count(*) from public.meeting_items_about_me() where meeting_key like 'zz-test%' and outside) = 3);

  d := public.my_day();
  perform pg_temp.ok('my day: ticket counts (open 2, due 1, watching 1)',
    (d #>> '{counts,mine}')::int = 2 and (d #>> '{counts,due}')::int = 1 and (d #>> '{counts,watching}')::int = 1, (d -> 'counts')::text);
  perform pg_temp.ok('my day: needs attention has overdue, high and the item due today',
    (select string_agg(x ->> 'type', ',') from jsonb_array_elements(d -> 'attention') x) like 'overdue,high,item%', (select string_agg(x ->> 'type', ',') from jsonb_array_elements(d -> 'attention') x));
  perform pg_temp.ok('my day: no team overview for non-admins', d -> 'team' = 'null'::jsonb);
  perform pg_temp.ok('my day: no meetings I did not attend', jsonb_array_length(d -> 'meetings') = 0);
  perform pg_temp.ok('my day: never carries a meeting summary', d::text not like '%secret%');
end $$;

-- the attendee ticks item 0 first, so there is something the assignee must not reach
do $$ begin
  perform pg_temp.be('erin@test.invalid');
  perform public.set_meeting_item('zz-test-1', 'action', 0, true);
end $$;

do $$
declare n int;
begin
  perform pg_temp.be('iwan@test.invalid');
  perform public.set_meeting_item('zz-test-1', 'action', 1, true);
  perform pg_temp.ok('(d) assignee can mark their own item done',
    exists (select 1 from public.meeting_item_status where meeting_key = 'zz-test-1' and idx = 1 and resolved and resolved_by = 'iwan@test.invalid'));
  perform public.set_meeting_item('zz-test-1', 'action', 1, false);
  perform pg_temp.ok('(d) ... and re-open it', exists (select 1 from public.meeting_item_status where meeting_key = 'zz-test-1' and idx = 1 and not resolved));
  perform pg_temp.ok('(d) assignee sees no other status of that meeting', (select count(*) from public.meeting_item_status where meeting_key = 'zz-test-1') = 1);
  update public.meeting_item_status set resolved = false where meeting_key = 'zz-test-1' and idx = 0;
  get diagnostics n = row_count;
  perform pg_temp.ok('(d) assignee cannot change the other item', n = 0);
  perform pg_temp.ok('(d) assignee cannot mark the other item', pg_temp.refused($q$ select public.set_meeting_item('zz-test-1', 'action', 0, false) $q$));
  perform pg_temp.ok('(d) ... not through the older function either', pg_temp.refused($q$ select public.set_meeting_item_about_me('zz-test-1', 0, false) $q$));
  perform pg_temp.ok('(d) assignee cannot mark a question of that meeting', pg_temp.refused($q$ select public.set_meeting_item('zz-test-1', 'question', 1, true) $q$));
  perform pg_temp.ok('(d) assignee cannot move their tick to another item', pg_temp.refused($q$ update public.meeting_item_status set idx = 0 where meeting_key = 'zz-test-1' $q$));
  perform public.set_meeting_item_about_me('zz-test-2', 0, true);
  perform pg_temp.ok('older meeting: I can tick the line that is mine', exists (select 1 from public.my_action_items() where meeting_key = 'zz-test-2' and idx = 0 and resolved));
  perform pg_temp.ok('older meeting: not somebody else''s line', pg_temp.refused($q$ select public.set_meeting_item_about_me('zz-test-2', 1, true) $q$));
  perform pg_temp.ok('no inserting items from the browser', pg_temp.refused($q$ insert into public.meeting_action_items (id, meeting_key, meeting_title, meeting_start, task) values ('zz-test-2#9', 'zz-test-2', 'x', now(), 'x') $q$));
  perform pg_temp.ok('no editing items from the browser', pg_temp.refused($q$ update public.meeting_action_items set assignee_emails = '{norma@test.invalid}' $q$));
  perform pg_temp.ok('no deleting items from the browser', pg_temp.refused($q$ delete from public.meeting_action_items $q$));
  perform pg_temp.ok('the name matcher is not callable from the browser', pg_temp.refused($q$ select public.match_staff_name('Beth') $q$));

-- 4. Staff who are not assignees ---------------------------------------------------------------------------------------
  perform pg_temp.be('norma@test.invalid');
  perform pg_temp.ok('(c) other staff see no items', not exists (select 1 from public.meeting_action_items));
  perform pg_temp.ok('(c) other staff see no meeting and no status',
    not exists (select 1 from public.meeting_notes where key like 'zz-test%') and not exists (select 1 from public.meeting_item_status where meeting_key like 'zz-test%'));
  perform pg_temp.ok('(c) other staff cannot mark anything', pg_temp.refused($q$ select public.set_meeting_item('zz-test-1', 'action', 1, true) $q$));
  perform pg_temp.ok('empty page: all counts zero, all lists empty',
    (select (d -> 'counts') = '{"mine":0,"due":0,"items":0,"watching":0}'::jsonb and d -> 'attention' = '[]' and d -> 'tickets' = '[]'
        and d -> 'watching' = '[]' and d -> 'items_open' = '[]' and d -> 'meetings' = '[]' from public.my_day() d), (public.my_day() -> 'counts')::text);

  perform pg_temp.be('gone@test.invalid');
  perform pg_temp.ok('someone listed on an item but not on the staff list sees nothing',
    not exists (select 1 from public.meeting_action_items) and public.my_day() is null and not exists (select 1 from public.my_action_items()));

-- 5. Attendee and admin ------------------------------------------------------------------------------------------------
  perform pg_temp.be('erin@test.invalid');
  perform pg_temp.ok('attendee sees the same tick the assignee set', exists (select 1 from public.meeting_item_status where meeting_key = 'zz-test-1' and idx = 1));
  perform pg_temp.ok('attendee''s own list follows the table, not the other person''s item',
    (select string_agg(meeting_key || '#' || idx, ',' order by meeting_key, idx) from public.my_action_items() where meeting_key like 'zz-test%') = 'zz-test-1#0,zz-test-2#1,zz-test-2#2',
    (select string_agg(meeting_key || '#' || idx, ',' order by meeting_key, idx) from public.my_action_items() where meeting_key like 'zz-test%'));

  perform pg_temp.be('adam@test.invalid');
  perform pg_temp.ok('admin gets the team overview (8 at most)', jsonb_array_length(public.my_day() -> 'team') between 1 and 8);
  perform pg_temp.ok('admin still cannot read other people''s items or meetings',
    not exists (select 1 from public.meeting_action_items) and not exists (select 1 from public.meeting_notes where key like 'zz-test%'));
end $$;

reset role;
set local role anon;
do $$ begin
  perform pg_temp.ok('not signed in: no items table', pg_temp.refused($q$ select 1 from public.meeting_action_items $q$));
  perform pg_temp.ok('not signed in: no my_day', pg_temp.refused($q$ select public.my_day() $q$));
end $$;
reset role;
