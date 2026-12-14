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

select set_config('request.jwt.claims', '{}', true);
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
declare
  target uuid;
begin
  if (select count(*) from public.profiles) <> 1 then raise exception 'Another private profile was returned'; end if;
  if (select count(*) from public.alumni_directory()) <> 1 then raise exception 'Public directory is missing mentor'; end if;
  begin
    update public.profiles set verification_status = 'verified' where id = auth.uid();
    raise exception 'Verification escalation unexpectedly succeeded';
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
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
  if (select unread_count from public.peer_inbox()) <> 1 then raise exception 'Unread count incorrect'; end if;
  perform public.mark_peer_conversation_read((select id from public.peer_inbox()), (select id from public.messages));
  if (select unread_count from public.peer_inbox()) <> 0 then raise exception 'Read receipt did not update'; end if;
end
$$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
  if exists (select 1 from public.messages) or exists (select 1 from public.peer_inbox())
    or exists (select 1 from public.mentorship_inbox()) then
    raise exception 'Unrelated user received private networking data';
  end if;
end
$$;
rollback;
