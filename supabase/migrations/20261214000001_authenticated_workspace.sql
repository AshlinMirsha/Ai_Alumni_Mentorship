-- Additive reconciliation of profiles created by either historical schema.
alter table public.profiles
  add column if not exists university text,
  add column if not exists major text,
  add column if not exists current_title text,
  add column if not exists location text,
  add column if not exists years_experience integer default 0,
  add column if not exists available_for_mentorship boolean not null default false,
  add column if not exists industry text,
  add column if not exists profile_visibility text not null default 'private'
    check (profile_visibility in ('public', 'university_only', 'private')),
  add column if not exists show_linkedin boolean not null default false;

-- Revoke historical verification codes shipped as fixtures. Preserve redemption history.
update public.company_verification_codes set status = 'revoked'
where code_hash in (
  '4b29bb3ff73e614bb5f84d0092c73d9e87707e44e99f57fa3c1c911cf232c1eb',
  'a8883e1c6b16d418dc47690623270428be014aa2d6507a21396fce6c5c0d24f0',
  '39a04f938d21c436b772b12bbda1c62f2f1165aebcf40c8fa216bb65ebcf997e'
) and status = 'active';

revoke all on function public.verify_and_redeem_company_code(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.verify_and_redeem_company_code(uuid, text, text, text) to service_role;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  metadata jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  if new.email is null then return new; end if;
  insert into public.profiles (
    id, email, full_name, role, institution, department, academic_year,
    graduation_year, "current_role", current_company, verification_status
  ) values (
    new.id, new.email, left(coalesce(nullif(trim(metadata->>'full_name'), ''), split_part(new.email, '@', 1)), 160),
    case when metadata->>'role' = 'alumni' then 'alumni' else 'student' end,
    left(metadata->>'institution', 160), left(metadata->>'department', 160),
    left(metadata->>'academic_year', 80),
    case when metadata->>'graduation_year' ~ '^[0-9]{4}$' then (metadata->>'graduation_year')::integer end,
    left(metadata->>'current_role', 160), left(metadata->>'current_company', 160), 'unverified'
  ) on conflict (id) do nothing;
  return new;
end;
$$;

insert into public.profiles (id, email, full_name, role)
select id, email, left(coalesce(nullif(trim(raw_user_meta_data->>'full_name'), ''), split_part(email, '@', 1)), 160),
  -- Existing user metadata is user-editable. Only server-managed app metadata
  -- is trusted for an existing non-privileged workspace role. Never backfill admin.
  case when raw_app_meta_data->>'role' = 'alumni' then 'alumni' else 'student' end
from auth.users
where email is not null
on conflict (id) do nothing;

-- Private profiles can only be read by their owners. Public networking fields use a bounded projection.
drop policy if exists "Authenticated users can view profiles" on public.profiles;
drop policy if exists "Public profiles are viewable by authenticated users" on public.profiles;
drop policy if exists "Public profiles read" on public.profiles;
drop policy if exists "Users can insert their own profile" on public.profiles;
drop policy if exists "Users can insert own profile" on public.profiles;
drop policy if exists "Users can update own profile" on public.profiles;
drop policy if exists "Users can update their own profile" on public.profiles;
create policy "Read own profile" on public.profiles for select to authenticated using (id = (select auth.uid()));
create policy "Edit own profile" on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));
revoke insert, update, delete on public.profiles from public, anon, authenticated;
grant update (
  full_name, department, academic_year, institution, graduation_year, headline, bio, desired_role,
  technical_skills, interests, career_goals, profile_visibility, available_for_mentorship, show_linkedin
) on public.profiles to authenticated;

create or replace function public.alumni_directory(profile_id uuid default null)
returns table (
  id uuid, full_name text, headline text, avatar_url text, "current_role" text, current_company text,
  institution text, department text, graduation_year integer, industry text, location text,
  years_experience integer, verified boolean, available boolean, bio text, linkedin_url text,
  skills jsonb, experience jsonb, education jsonb
) language sql stable security definer set search_path = '' as $$
  select p.id, p.full_name, p.headline, p.avatar_url, coalesce(p."current_role",p.current_title),
    p.current_company, coalesce(p.institution,p.university), coalesce(p.department,p.major),
    p.graduation_year, p.industry, coalesce(p.city,p.location), p.years_experience,
    p.verification_status = 'verified',
    coalesce(p.available_for_mentorship, false) and p.verification_status = 'verified',
    p.bio, case when p.show_linkedin then p.linkedin_url end,
    coalesce(p.technical_skills, '[]'::jsonb), coalesce(p.work_experience, '[]'::jsonb),
    coalesce(p.detailed_education, '[]'::jsonb)
  from public.profiles p
  where auth.uid() is not null and p.role = 'alumni'
    and exists(select 1 from auth.users u where u.id = p.id and u.email_confirmed_at is not null)
    and (profile_id is null or p.id = profile_id)
    and (p.id = auth.uid() or p.profile_visibility = 'public' or (
      p.profile_visibility = 'university_only' and nullif(trim(p.institution), '') is not null and exists (
        select 1 from public.profiles viewer where viewer.id = auth.uid()
        and viewer.company_id = p.company_id and viewer.verified_at is not null and p.verified_at is not null
      )
    ))
  order by p.full_name, p.id;
$$;
revoke all on function public.alumni_directory(uuid) from public, anon;
grant execute on function public.alumni_directory(uuid) to authenticated;

create table public.user_preferences (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  settings jsonb not null check (jsonb_typeof(settings) = 'object' and octet_length(settings::text) < 16000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.user_preferences enable row level security;
create policy "Manage own preferences" on public.user_preferences for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create trigger set_preferences_updated_at before update on public.user_preferences
  for each row execute function public.handle_updated_at();

create table public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) between 1 and 160),
  description text not null default '',
  starts_at timestamptz not null,
  location text not null default '',
  published boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index events_upcoming on public.events(starts_at) where published;
create trigger set_events_updated_at before update on public.events
  for each row execute function public.handle_updated_at();
create table public.event_registrations (
  event_id uuid references public.events(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
alter table public.events enable row level security;
alter table public.event_registrations enable row level security;
create policy "Read published events" on public.events for select to authenticated using (published);
create policy "Read own registration" on public.event_registrations for select to authenticated using (user_id = (select auth.uid()));
create policy "Cancel own registration" on public.event_registrations for delete to authenticated using (user_id = (select auth.uid()));
create policy "Register for upcoming event" on public.event_registrations for insert to authenticated with check (
  user_id = (select auth.uid()) and exists (select 1 from public.events e where e.id = event_id and e.starts_at > now())
);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('mentorship', 'message', 'event')),
  title text not null,
  body text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index notifications_owner_date on public.notifications(user_id, created_at desc);
alter table public.notifications enable row level security;
create policy "Read own notifications" on public.notifications for select to authenticated using (user_id = (select auth.uid()));
create policy "Mark own notifications read" on public.notifications for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
revoke insert, update, delete on public.notifications from public, anon, authenticated;
grant update (read_at) on public.notifications to authenticated;

create table public.ai_request_limits (
  user_id uuid not null references public.profiles(id) on delete cascade,
  bucket text not null,
  window_start timestamptz not null,
  request_count integer not null check (request_count > 0),
  primary key (user_id, bucket)
);
alter table public.ai_request_limits enable row level security;
create or replace function public.consume_ai_limit(actor uuid, bucket_name text, max_per_minute integer)
returns boolean language sql security definer set search_path = '' as $$
  insert into public.ai_request_limits as limits (user_id, bucket, window_start, request_count)
  values (actor, bucket_name, date_trunc('minute', now()), 1)
  on conflict (user_id, bucket) do update
  set window_start = excluded.window_start,
      request_count = case when limits.window_start = excluded.window_start then limits.request_count + 1 else 1 end
  returning request_count <= max_per_minute
$$;
revoke all on function public.consume_ai_limit(uuid, text, integer) from public, anon, authenticated;
grant execute on function public.consume_ai_limit(uuid, text, integer) to service_role;

-- AI turns and reviews can be written only by validated application routes.
revoke insert, update, delete on public.career_assistant_messages, public.student_resume_reviews
  from public, anon, authenticated;

create or replace function public.save_workspace_settings(
  new_name text, new_department text, new_year text, new_graduation integer,
  new_bio text, new_headline text, new_target text, visibility text, availability boolean,
  linkedin boolean, preferences jsonb
) returns void language plpgsql security invoker set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  update public.profiles
  set full_name = new_name, department = new_department, academic_year = new_year, graduation_year = new_graduation,
      bio = new_bio, headline = new_headline, desired_role = new_target, profile_visibility = visibility,
      available_for_mentorship = availability, show_linkedin = linkedin
  where id = auth.uid();
  insert into public.user_preferences (user_id, settings) values (auth.uid(), preferences)
  on conflict (user_id) do update set settings = excluded.settings;
end;
$$;
grant update (graduation_year) on public.profiles to authenticated;
revoke all on function public.save_workspace_settings(text,text,text,integer,text,text,text,text,boolean,boolean,jsonb)
  from public, anon;
grant execute on function public.save_workspace_settings(text,text,text,integer,text,text,text,text,boolean,boolean,jsonb)
  to authenticated;

create or replace function public.update_roadmap_stage(target text, stage_id text, new_status text)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  snapshot jsonb;
  updated jsonb;
  progress integer;
begin
  if new_status is null or new_status not in ('not_started', 'in_progress', 'completed') then
    raise exception 'Invalid milestone status' using errcode = '22023';
  end if;
  select stages into snapshot from public.student_career_roadmaps
    where user_id = auth.uid() and target_role = target for update;
  if snapshot is null or not exists (select 1 from jsonb_array_elements(snapshot) s where s->>'id' = stage_id) then
    raise exception 'Milestone is unavailable' using errcode = '42501';
  end if;
  select jsonb_agg(case when item->>'id' = stage_id then jsonb_set(item, '{status}', to_jsonb(new_status))
    else item end order by pos)
  into updated from jsonb_array_elements(snapshot) with ordinality as elements(item, pos);
  select coalesce(round(100.0 * count(*) filter (where item->>'status' = 'completed') / nullif(count(*), 0)), 0)
    into progress from jsonb_array_elements(updated) item;
  update public.student_career_roadmaps set stages = updated, completion_percentage = progress, updated_at = now()
    where user_id = auth.uid() and target_role = target;
  return updated;
end;
$$;
revoke all on function public.update_roadmap_stage(text,text,text) from public, anon;
grant execute on function public.update_roadmap_stage(text,text,text) to authenticated;

create or replace function public.search_alumni(
  query text, industry_filter text, skill_filter text, minimum_experience integer,
  available_only boolean, result_page integer
) returns jsonb language sql stable security invoker set search_path = '' as $$
  with matching as (
    select a.* from public.alumni_directory() a
    where (nullif(query, '') is null or
      strpos(lower(concat_ws(' ', a.full_name, a.current_role, a.current_company, a.department, a.industry, a.skills)), lower(query)) > 0)
      and (nullif(industry_filter,'') is null or strpos(lower(a.industry), lower(industry_filter)) > 0)
      and (nullif(skill_filter,'') is null or exists (
        select 1 from jsonb_array_elements(case when jsonb_typeof(a.skills) = 'array' then a.skills else '[]'::jsonb end) skill
        where strpos(lower(coalesce(skill->>'name', skill #>> '{}')), lower(skill_filter)) > 0
      ))
      and coalesce(a.years_experience, 0) >= coalesce(minimum_experience, 0)
      and (not coalesce(available_only, false) or a.available)
  ), page as (
    select * from matching order by full_name, id offset (greatest(least(coalesce(result_page,1),1000),1)-1)*100 limit 100
  )
  select jsonb_build_object(
    'records', coalesce((select jsonb_agg(to_jsonb(p) order by p.full_name, p.id) from page p), '[]'::jsonb),
    'hasMore', (select count(*) from matching) > greatest(least(coalesce(result_page,1),1000),1)*100
  );
$$;
revoke all on function public.search_alumni(text,text,text,integer,boolean,integer) from public, anon;
grant execute on function public.search_alumni(text,text,text,integer,boolean,integer) to authenticated;

create or replace function public.save_ai_turn(
  actor uuid, thread uuid, question text, response text, followups jsonb, actions jsonb
) returns uuid language plpgsql security invoker set search_path = '' as $$
declare
  current_thread uuid := thread;
begin
  if current_thread is null then
    insert into public.career_assistant_conversations(user_id,title)
      values (actor, left(question, 60)) returning id into current_thread;
  else
    update public.career_assistant_conversations set updated_at = now()
    where id = current_thread and user_id = actor;
    if not found then raise exception 'Conversation unavailable' using errcode = '42501'; end if;
  end if;
  insert into public.career_assistant_messages (conversation_id,user_id,role,content,created_at)
    values (current_thread,actor,'user',question,clock_timestamp());
  insert into public.career_assistant_messages (conversation_id,user_id,role,content,suggestions,suggested_actions,created_at)
    values (current_thread,actor,'assistant',response,followups,actions,clock_timestamp());
  return current_thread;
end;
$$;
revoke all on function public.save_ai_turn(uuid,uuid,text,text,jsonb,jsonb) from public, anon, authenticated;
grant execute on function public.save_ai_turn(uuid,uuid,text,text,jsonb,jsonb) to service_role;

drop policy if exists "Authenticated avatar upload" on storage.objects;
drop policy if exists "Authenticated avatar update" on storage.objects;
create policy "Upload own avatars" on storage.objects for insert to authenticated with check (
  bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text
);

-- Historical schemas sometimes limited this check to two roles. Auth signups remain limited by the trigger.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check check (role in ('student', 'alumni', 'admin'));

create or replace function public.respect_notification_preferences()
returns trigger language plpgsql security invoker set search_path = '' as $$
declare
  enabled text;
begin
  select settings->'notificationPreferences'->>case new.kind
    when 'message' then 'messages' when 'mentorship' then 'mentorshipRequests' else 'careerReminders' end
    into enabled from public.user_preferences where user_id = new.user_id;
  if enabled = 'false' then return null; end if;
  return new;
end;
$$;
create trigger filter_notification_preferences before insert on public.notifications
  for each row execute function public.respect_notification_preferences();
