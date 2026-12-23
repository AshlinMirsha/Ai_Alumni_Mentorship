-- Run only on a disposable database after migrations, as postgres.
begin;
insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at) values
 ('10000000-0000-0000-0000-000000000001', 'student@example.test', '{"role":"student","full_name":"Student Test"}', now()),
 ('10000000-0000-0000-0000-000000000002', 'alumni@example.test', '{"role":"alumni","full_name":"Alumni Test"}', now()),
 ('10000000-0000-0000-0000-000000000003', 'other@example.test', '{"role":"admin","full_name":"Other Test"}', now());
do $$
begin
  if not exists (select 1 from public.profiles where email = 'other@example.test' and role = 'student') then
    raise exception 'Client-supplied administrative role was not rejected';
  end if;
  if not exists (select 1 from public.profiles where email = 'alumni@example.test' and role = 'alumni' and verification_status = 'unverified') then
    raise exception 'Alumni should start unverified';
  end if;
end
$$;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
update public.profiles set verification_status = 'verified', profile_visibility = 'public', available_for_mentorship = true
where email = 'alumni@example.test';
update public.profiles set technical_skills = '["PostgreSQL",{"name":"postgresql"},"TypeScript"]'
where email = 'alumni@example.test';
insert into public.events (id, title, starts_at, published)
values ('20000000-0000-0000-0000-000000000001', 'Test career event', now() + interval '2 days', true);
insert into public.institutions (id, name)
values ('30000000-0000-0000-0000-000000000001', 'Test institution');
update public.profiles set verified_institution_id = '30000000-0000-0000-0000-000000000001'
where email in ('student@example.test', 'alumni@example.test');

select set_config('request.jwt.claims', '{}', true);
set session authorization authenticator;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
declare
  target uuid;
begin
  if (select count(*) from public.profiles) <> 1 then raise exception 'Another private profile was returned'; end if;
  if (select count(*) from public.alumni_directory()) <> 1 then raise exception 'Public directory is missing mentor'; end if;
  if (select jsonb_array_length(skills) from public.alumni_directory()) <> 2 then
    raise exception 'Directory skills were not normalized';
  end if;
  begin
    update public.profiles set verification_status = 'verified' where id = auth.uid();
    raise exception 'Verification escalation unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.profiles set role = 'admin' where id = auth.uid();
    raise exception 'Role escalation unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  target := public.request_mentorship('10000000-0000-0000-0000-000000000002','Portfolio','I need advice on building a portfolio.');
  begin
    perform public.request_mentorship('10000000-0000-0000-0000-000000000002','Portfolio','I need advice on building a portfolio.');
    raise exception 'Duplicate request unexpectedly succeeded';
  exception when unique_violation then null;
  end;
  begin
    perform public.decide_mentorship(target,'accepted');
    raise exception 'Student accepted their own request';
  exception when insufficient_privilege then null;
  end;
  perform public.decide_mentorship(target,'cancelled');
  if not exists (select 1 from public.mentorship_inbox() where id = target and status = 'cancelled') then
    raise exception 'Cancellation was not persisted';
  end if;
  perform public.request_mentorship('10000000-0000-0000-0000-000000000002','Interview','I need advice on preparing for an interview.');
  perform public.save_workspace_settings('Student Test','Engineering','Second year',2028,'','','Database Engineer',
    'private',false,false,'{"appearance":{"theme":"dark"}}');
  if (select settings->'appearance'->>'theme' from public.user_preferences) <> 'dark' then
    raise exception 'Workspace settings were not saved';
  end if;
  insert into public.event_registrations(event_id, user_id) values
    ('20000000-0000-0000-0000-000000000001', auth.uid());
  if (select count(*) from public.event_registrations) <> 1 then raise exception 'RSVP was not saved'; end if;
  perform public.save_roadmap_plan('Database Engineer', (
    select jsonb_agg(jsonb_build_object('id', 'stage-' || n, 'stepNumber', n, 'status', 'not_started',
        'title', 'Learning stage ' || n) order by n) from generate_series(1, 6) n
  ), false);
  perform public.update_roadmap_stage('Database Engineer', 'stage-1', 'completed');
  if public.read_roadmap_stages('Database Engineer')->0->>'status' <> 'completed' then
    raise exception 'Relational roadmap progress was not saved';
  end if;
  perform public.save_roadmap_plan('Database Engineer', public.read_roadmap_stages('Database Engineer'), false);
  if public.read_roadmap_stages('Database Engineer')->0->>'status' <> 'completed' then
    raise exception 'Regenerating the plan erased completed milestones';
  end if;
end
$$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
do $$
declare
  thread uuid;
begin
  thread := public.decide_mentorship((select id from public.mentorship_inbox() where status = 'pending'),'accepted');
  if thread is null then raise exception 'Acceptance did not create a conversation'; end if;
  perform public.send_peer_message(thread,'Welcome to your mentorship.');
  if (select count(*) from public.messages) <> 1 then raise exception 'Participant cannot read thread'; end if;
end
$$;
update public.profiles set profile_visibility = 'university_only' where id = auth.uid();
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
  if (select count(*) from public.alumni_directory()) <> 1 then raise exception 'Verified institution cannot view alumni'; end if;
  if (select unread_count from public.peer_inbox()) <> 1 then raise exception 'Unread count incorrect'; end if;
  perform public.mark_peer_conversation_read((select id from public.peer_inbox()), (select id from public.messages));
  if (select unread_count from public.peer_inbox()) <> 0 then raise exception 'Read receipt did not update'; end if;
end
$$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
  if exists (select 1 from public.alumni_directory()) then raise exception 'Institution-only profile was disclosed'; end if;
  if exists (select 1 from public.messages) or exists (select 1 from public.peer_inbox())
    or exists (select 1 from public.mentorship_inbox())
    or exists (select 1 from public.user_preferences) or exists (select 1 from public.event_registrations)
    or exists (select 1 from public.roadmap_milestones) then
    raise exception 'Unrelated user received private networking data';
  end if;
end
$$;

reset role;
reset session authorization;
insert into public.mentorship_requests (id, student_id, alumni_id, status, topic, message)
values ('40000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000003',
  '10000000-0000-0000-0000-000000000002', 'accepted', 'Legacy request', 'Existing approved mentorship.');
insert into public.conversations (id, created_by)
values ('40000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002');
insert into public.conversation_participants (conversation_id, profile_id)
select '40000000-0000-0000-0000-000000000002', id from public.profiles
where id in ('10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000003');

\ir ../supabase/migrations/20261214000005_legacy_mentorship_history.sql

do $$
declare
  thread uuid;
begin
  select conversation_id into thread from public.mentorship_connections
    where request_id = '40000000-0000-0000-0000-000000000001';
  if thread is null or thread = '40000000-0000-0000-0000-000000000002'
    or (select count(*) from public.conversation_participants where conversation_id = thread) <> 2 then
    raise exception 'Legacy mentorship did not receive a two-person thread';
  end if;
  if (select count(*) from public.mentorship_request_history where request_id = '40000000-0000-0000-0000-000000000001') <> 2 then
    raise exception 'Legacy request history was not backfilled';
  end if;
end
$$;
rollback;
