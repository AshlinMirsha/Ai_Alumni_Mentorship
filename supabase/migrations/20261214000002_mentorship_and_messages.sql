alter table public.mentorship_requests drop constraint if exists mentorship_requests_status_check;
alter table public.mentorship_requests add constraint mentorship_requests_status_check
  check (status in ('pending', 'accepted', 'declined', 'cancelled', 'completed'));
alter table public.mentorship_requests add column if not exists decision_reason text;
create index if not exists mentorship_student_recent on public.mentorship_requests(student_id, created_at desc);
create index if not exists mentorship_alumni_recent on public.mentorship_requests(alumni_id, created_at desc);
drop policy if exists "Students can create mentorship requests" on public.mentorship_requests;
drop policy if exists "Participants can update their mentorship requests" on public.mentorship_requests;
revoke insert, update, delete on public.mentorship_requests from public, anon, authenticated;

create table public.mentorship_request_history (
  id bigint generated always as identity primary key,
  request_id uuid not null references public.mentorship_requests(id) on delete cascade,
  actor_id uuid references public.profiles(id) on delete set null,
  status text not null check (status in ('pending','accepted','declined','cancelled','completed')),
  reason text,
  created_at timestamptz not null default now()
);
alter table public.mentorship_request_history enable row level security;
create policy "Participants read request history" on public.mentorship_request_history
  for select to authenticated using (exists (
    select 1 from public.mentorship_requests r where r.id = request_id
      and auth.uid() in (r.student_id, r.alumni_id)
  ));
create index mentorship_history_request on public.mentorship_request_history(request_id, created_at);
alter table public.conversation_participants add column if not exists last_read_at timestamptz;
create index if not exists conversation_member_lookup on public.conversation_participants(profile_id, conversation_id);
create index if not exists conversation_messages_recent on public.messages(conversation_id, created_at desc, id desc);

create table public.mentorship_connections (
  student_id uuid not null references public.profiles(id) on delete cascade,
  alumni_id uuid not null references public.profiles(id) on delete cascade,
  request_id uuid not null unique references public.mentorship_requests(id) on delete cascade,
  conversation_id uuid not null unique references public.conversations(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (student_id, alumni_id),
  check (student_id <> alumni_id)
);
alter table public.mentorship_connections enable row level security;
create policy "Participants read connections" on public.mentorship_connections for select to authenticated
  using (auth.uid() in (student_id, alumni_id));

create or replace function public.is_conversation_member(target uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.conversation_participants p
    where p.conversation_id = target and p.profile_id = auth.uid()
  )
$$;
revoke all on function public.is_conversation_member(uuid) from public, anon;
grant execute on function public.is_conversation_member(uuid) to authenticated;

drop policy if exists "Participants can view their conversations" on public.conversations;
drop policy if exists "Authenticated users can create conversations" on public.conversations;
drop policy if exists "Participants can view messages in their conversations" on public.messages;
drop policy if exists "Participants can insert messages" on public.messages;
create policy "Members read conversations" on public.conversations for select to authenticated
  using (public.is_conversation_member(id));
create policy "Members read other participants" on public.conversation_participants for select to authenticated
  using (public.is_conversation_member(conversation_id));
create policy "Members read messages" on public.messages for select to authenticated
  using (public.is_conversation_member(conversation_id));
revoke insert, update, delete on public.conversations, public.conversation_participants, public.messages
  from public, anon, authenticated;

create or replace function public.request_mentorship(mentor uuid, request_topic text, request_message text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  request_id uuid;
begin
  if actor is null or actor = mentor or not exists (
    select 1 from public.profiles where id = actor and role = 'student'
  ) or not exists (select 1 from public.alumni_directory(mentor) a where a.available) then
    raise exception 'Mentor is unavailable for requests' using errcode = '42501';
  end if;
  if length(trim(coalesce(request_topic,''))) not between 1 and 120 or
     length(trim(coalesce(request_message,''))) not between 15 and 3000 then
    raise exception 'Invalid request topic or message' using errcode = '22023';
  end if;

  -- Serialize creation and decisions for this pair while retaining pre-existing history.
  perform pg_advisory_xact_lock(hashtextextended(actor::text || ':' || mentor::text, 0));
  if exists (select 1 from public.mentorship_requests
      where student_id = actor and alumni_id = mentor and status in ('pending','accepted')) then
    raise exception 'A pending request or active connection already exists' using errcode = '23505';
  end if;
  insert into public.mentorship_requests (student_id, alumni_id, topic, message)
    values (actor, mentor, trim(request_topic), trim(request_message)) returning id into request_id;
  insert into public.mentorship_request_history (request_id, actor_id, status) values (request_id, actor, 'pending');
  insert into public.notifications (user_id, kind, title, body)
    values (mentor, 'mentorship', 'New mentorship request', trim(request_topic));
  return request_id;
end;
$$;

create or replace function public.decide_mentorship(target uuid, decision text, reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  request public.mentorship_requests;
  thread uuid;
begin
  select * into request from public.mentorship_requests
  where id = target and actor in (student_id, alumni_id);
  if not found then raise exception 'Request is unavailable' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(request.student_id::text || ':' || request.alumni_id::text, 0));
  select * into request from public.mentorship_requests where id = target for update;
  if request.status <> 'pending' then
    raise exception 'This request is already resolved' using errcode = '23505';
  end if;
  if decision = 'cancelled' and actor = request.student_id then
    null;
  elsif decision in ('accepted','declined') and actor = request.alumni_id and exists (
    select 1 from public.profiles where id = actor and role = 'alumni'
      and (decision = 'declined' or verification_status = 'verified')
  ) then
    if decision = 'accepted' then
      insert into public.conversations (created_by) values (actor) returning id into thread;
      insert into public.conversation_participants (conversation_id, profile_id)
        values (thread, request.student_id), (thread, request.alumni_id);
      insert into public.mentorship_connections (student_id, alumni_id, request_id, conversation_id)
        values (request.student_id, request.alumni_id, target, thread);
    end if;
  else
    raise exception 'You cannot make this decision' using errcode = '42501';
  end if;
  if reason is not null and length(reason) > 500 then
    raise exception 'Reason is too long' using errcode = '22023';
  end if;
  update public.mentorship_requests set status = decision, decision_reason = reason, updated_at = now() where id = target;
  insert into public.mentorship_request_history (request_id, actor_id, status, reason)
    values (target, actor, decision, reason);
  insert into public.notifications (user_id, kind, title, body)
    values (case when actor = request.student_id then request.alumni_id else request.student_id end,
      'mentorship', 'Mentorship request ' || decision, request.topic);
  return thread;
end;
$$;

create or replace function public.mentorship_inbox()
returns table (
  id uuid, student_id uuid, alumni_id uuid, status text, topic text, message text,
  created_at timestamptz, reason text, student_name text, alumni_name text,
  alumni_title text, alumni_company text, conversation_id uuid, history jsonb
) language sql stable security definer set search_path = '' as $$
  select r.id, r.student_id, r.alumni_id, r.status, r.topic, r.message, r.created_at, r.decision_reason,
    s.full_name, a.full_name, coalesce(a."current_role",a.current_title), a.current_company, c.conversation_id,
    coalesce((select jsonb_agg(jsonb_build_object('status', h.status, 'at', h.created_at) order by h.created_at, h.id)
      from public.mentorship_request_history h where h.request_id = r.id), '[]'::jsonb)
  from public.mentorship_requests r
  join public.profiles s on s.id = r.student_id join public.profiles a on a.id = r.alumni_id
  left join public.mentorship_connections c on c.request_id = r.id
  where auth.uid() in (r.student_id, r.alumni_id)
  order by r.created_at desc;
$$;

create or replace function public.send_peer_message(target uuid, text_content text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  message_id uuid;
  recipient uuid;
begin
  if not public.is_conversation_member(target) then
    raise exception 'Conversation is unavailable' using errcode = '42501';
  end if;
  if length(trim(coalesce(text_content,''))) not between 1 and 10000 then
    raise exception 'Invalid message length' using errcode = '22023';
  end if;
  insert into public.messages (conversation_id, sender_id, role, content)
    values (target, actor, 'user', trim(text_content)) returning id into message_id;
  update public.conversations set updated_at = now() where id = target;
  for recipient in select profile_id from public.conversation_participants
    where conversation_id = target and profile_id <> actor
  loop
    insert into public.notifications (user_id, kind, title, body)
      values (recipient, 'message', 'New message', 'You have a new mentorship message.');
  end loop;
  return message_id;
end;
$$;

create or replace function public.mark_peer_conversation_read(target uuid, through_message uuid)
returns void language sql security definer set search_path = '' as $$
  update public.conversation_participants p set last_read_at = greatest(p.last_read_at, m.created_at)
  from public.messages m where p.conversation_id = target and p.profile_id = auth.uid()
    and m.id = through_message and m.conversation_id = p.conversation_id;
$$;

create or replace function public.peer_inbox()
returns table (
  id uuid, participant_id uuid, participant_name text, participant_role text, participant_company text,
  participant_avatar text, participant_read_at timestamptz,
  last_message text, last_message_at timestamptz, unread_count bigint
) language sql stable security definer set search_path = '' as $$
  select c.id, peer.id, peer.full_name, coalesce(peer."current_role", peer.department, ''),
    coalesce(peer.current_company, peer.institution, ''), peer.avatar_url, other.last_read_at,
    m.content, coalesce(m.created_at, c.created_at),
    (select count(*) from public.messages unread where unread.conversation_id = c.id
      and unread.sender_id <> self.profile_id and (self.last_read_at is null or unread.created_at > self.last_read_at))
  from public.conversation_participants self
  join public.conversations c on c.id = self.conversation_id and c.conversation_type = 'peer'
  join lateral (select p.* from public.conversation_participants p
    where p.conversation_id = c.id and p.profile_id <> self.profile_id order by p.joined_at, p.profile_id limit 1) other on true
  join public.profiles peer on peer.id = other.profile_id
  left join lateral (select q.content, q.created_at from public.messages q
    where q.conversation_id = c.id order by q.created_at desc, q.id desc limit 1) m on true
  where self.profile_id = auth.uid()
  order by coalesce(m.created_at, c.created_at) desc;
$$;

revoke all on function public.request_mentorship(uuid,text,text), public.decide_mentorship(uuid,text,text),
  public.mentorship_inbox(), public.send_peer_message(uuid,text), public.mark_peer_conversation_read(uuid,uuid),
  public.peer_inbox() from public, anon;
grant execute on function public.request_mentorship(uuid,text,text), public.decide_mentorship(uuid,text,text),
  public.mentorship_inbox(), public.send_peer_message(uuid,text), public.mark_peer_conversation_read(uuid,uuid),
  public.peer_inbox() to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
      alter publication supabase_realtime add table public.messages;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'conversation_participants') then
      alter publication supabase_realtime add table public.conversation_participants;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'notifications') then
      alter publication supabase_realtime add table public.notifications;
    end if;
  end if;
end
$$;
