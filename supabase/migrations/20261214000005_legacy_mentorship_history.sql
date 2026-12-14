-- Retain old requests and messages when upgrading an existing workspace.
insert into public.mentorship_request_history (request_id, actor_id, status, created_at)
select r.id, r.student_id, 'pending', r.created_at
from public.mentorship_requests r
where not exists (select 1 from public.mentorship_request_history h where h.request_id = r.id);

insert into public.mentorship_request_history (request_id, actor_id, status, reason, created_at)
select r.id, null, r.status, r.decision_reason, greatest(r.created_at, r.updated_at)
from public.mentorship_requests r
where r.status <> 'pending' and not exists (
  select 1 from public.mentorship_request_history h where h.request_id = r.id and h.status = r.status
);

do $$
declare
  request record;
  thread uuid;
begin
  for request in
    select distinct on (r.student_id, r.alumni_id) r.id, r.student_id, r.alumni_id, r.updated_at
    from public.mentorship_requests r
    where r.status = 'accepted' and r.student_id <> r.alumni_id
      and not exists (select 1 from public.mentorship_connections c
        where c.student_id = r.student_id and c.alumni_id = r.alumni_id)
    order by r.student_id, r.alumni_id, r.updated_at desc, r.id desc
  loop
    -- Only reuse a peer thread whose membership exactly matches the request.
    select c.id into thread from public.conversations c
    join public.conversation_participants student on student.conversation_id = c.id and student.profile_id = request.student_id
    join public.conversation_participants alumni on alumni.conversation_id = c.id and alumni.profile_id = request.alumni_id
    where c.conversation_type = 'peer'
      and not exists (select 1 from public.conversation_participants extra
        where extra.conversation_id = c.id and extra.profile_id not in (request.student_id, request.alumni_id))
      and not exists (select 1 from public.mentorship_connections linked where linked.conversation_id = c.id)
    order by c.updated_at desc, c.id
    limit 1;

    if thread is null then
      insert into public.conversations (created_by) values (request.alumni_id) returning id into thread;
      insert into public.conversation_participants (conversation_id, profile_id)
        values (thread, request.student_id), (thread, request.alumni_id);
    end if;

    insert into public.mentorship_connections (student_id, alumni_id, request_id, conversation_id, created_at)
      values (request.student_id, request.alumni_id, request.id, thread, request.updated_at);
  end loop;
end
$$;
