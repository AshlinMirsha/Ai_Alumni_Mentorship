create table public.skills (
  id bigint generated always as identity primary key,
  normalized_name text not null unique check (length(normalized_name) between 1 and 160),
  created_at timestamptz not null default now()
);

create table public.profile_skills (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  skill_id bigint not null references public.skills(id),
  name text not null check (length(name) between 1 and 160),
  created_at timestamptz not null default now(),
  primary key (profile_id, skill_id)
);
create index profile_skills_skill_id_idx on public.profile_skills(skill_id);
alter table public.skills enable row level security;
alter table public.profile_skills enable row level security;
revoke all on public.skills, public.profile_skills from public, anon, authenticated;

create function public.sync_profile_skills(target uuid, source jsonb)
returns void language plpgsql set search_path = '' as $$
begin
  -- Sync within the profile transaction. The JSON retains rich legacy skill metadata.
  if jsonb_typeof(source) is distinct from 'array' then source := '[]'::jsonb; end if;
  with names as (
    select trim(case jsonb_typeof(item) when 'string' then item #>> '{}'
      when 'object' then coalesce(item->>'name', item->>'title') end) as name
    from jsonb_array_elements(source) item
  )
  insert into public.skills (normalized_name)
  select distinct lower(name) from names where length(name) between 1 and 160
  order by lower(name)
  on conflict (normalized_name) do nothing;

  delete from public.profile_skills where profile_id = target;
  with names as (
    select trim(case jsonb_typeof(item) when 'string' then item #>> '{}'
      when 'object' then coalesce(item->>'name', item->>'title') end) as name
    from jsonb_array_elements(source) item
  )
  insert into public.profile_skills (profile_id, skill_id, name)
  select target, s.id, min(n.name)
  from names n join public.skills s on s.normalized_name = lower(n.name)
  group by s.id;
end;
$$;
revoke execute on function public.sync_profile_skills(uuid, jsonb) from public, anon, authenticated;

create function public.sync_profile_skills_on_write()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.sync_profile_skills(new.id, new.technical_skills);
  return new;
end;
$$;
revoke execute on function public.sync_profile_skills_on_write() from public, anon, authenticated;
create trigger sync_profile_skills after insert or update of technical_skills on public.profiles
  for each row execute function public.sync_profile_skills_on_write();

do $$
declare profile record;
begin
  for profile in select id, technical_skills from public.profiles where technical_skills is not null
  loop
    perform public.sync_profile_skills(profile.id, profile.technical_skills);
  end loop;
end
$$;

create table public.institutions (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (length(trim(name)) between 1 and 160),
  created_at timestamptz not null default now()
);
alter table public.institutions enable row level security;
revoke all on public.institutions from public, anon, authenticated;
grant select, insert, update on public.institutions to service_role;
alter table public.profiles add column verified_institution_id uuid references public.institutions(id) on delete set null;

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
    coalesce((select jsonb_agg(ps.name order by ps.name)
      from public.profile_skills ps where ps.profile_id = p.id), '[]'::jsonb),
    coalesce(p.work_experience, '[]'::jsonb), coalesce(p.detailed_education, '[]'::jsonb)
  from public.profiles p
  where auth.uid() is not null and p.role = 'alumni'
    and exists(select 1 from auth.users u where u.id = p.id and u.email_confirmed_at is not null)
    and (profile_id is null or p.id = profile_id)
    and (p.id = auth.uid() or p.profile_visibility = 'public' or (
      p.profile_visibility = 'university_only' and p.verified_institution_id is not null and exists (
        select 1 from public.profiles viewer where viewer.id = auth.uid()
        and viewer.verified_institution_id = p.verified_institution_id
      )
    ))
  order by p.full_name, p.id;
$$;

create table public.roadmap_milestones (
  roadmap_id uuid not null references public.student_career_roadmaps(id) on delete cascade,
  position integer not null check (position > 0),
  milestone_key text not null,
  status text not null check (status in ('not_started', 'in_progress', 'completed')),
  details jsonb not null check (jsonb_typeof(details) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (roadmap_id, position)
);
alter table public.roadmap_milestones enable row level security;
revoke all on public.roadmap_milestones from public, anon, authenticated;
grant select on public.roadmap_milestones to authenticated;
create policy "Read milestones for own roadmap" on public.roadmap_milestones
  for select to authenticated using (exists (
    select 1 from public.student_career_roadmaps r
    where r.id = roadmap_id and r.user_id = (select auth.uid())
  ));

create function public.sync_roadmap_milestones(target uuid, source jsonb)
returns void language plpgsql set search_path = '' as $$
begin
  if jsonb_typeof(source) is distinct from 'array' then source := '[]'::jsonb; end if;
  insert into public.roadmap_milestones as existing (roadmap_id, position, milestone_key, status, details)
  select target, pos::integer, item->>'id',
    case when item->>'status' in ('not_started', 'in_progress', 'completed') then item->>'status' else 'not_started' end,
    item - 'id' - 'status' - 'stepNumber'
  from jsonb_array_elements(source) with ordinality as stages(item, pos)
  where jsonb_typeof(item) = 'object' and nullif(item->>'id', '') is not null
  on conflict (roadmap_id, position) do update
    set milestone_key = excluded.milestone_key, status = excluded.status,
        details = excluded.details, updated_at = now()
    where (existing.milestone_key, existing.status, existing.details)
      is distinct from (excluded.milestone_key, excluded.status, excluded.details);

  delete from public.roadmap_milestones m where m.roadmap_id = target and not exists (
    select 1 from jsonb_array_elements(source) with ordinality as stages(item, pos)
    where pos = m.position and jsonb_typeof(item) = 'object' and nullif(item->>'id', '') is not null
  );
end;
$$;
revoke execute on function public.sync_roadmap_milestones(uuid, jsonb) from public, anon, authenticated;

create function public.sync_roadmap_milestones_on_write()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.sync_roadmap_milestones(new.id, new.stages);
  return new;
end;
$$;
revoke execute on function public.sync_roadmap_milestones_on_write() from public, anon, authenticated;
create trigger sync_roadmap_milestones after insert or update of stages on public.student_career_roadmaps
  for each row execute function public.sync_roadmap_milestones_on_write();

do $$
declare roadmap record;
begin
  for roadmap in select id, stages from public.student_career_roadmaps
  loop
    perform public.sync_roadmap_milestones(roadmap.id, roadmap.stages);
  end loop;
end
$$;

create function public.read_roadmap_stages(target text)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce(jsonb_agg(m.details || jsonb_build_object(
    'id', m.milestone_key, 'stepNumber', m.position, 'status', m.status) order by m.position), '[]'::jsonb)
  from public.student_career_roadmaps r
  join public.roadmap_milestones m on m.roadmap_id = r.id
  where r.user_id = (select auth.uid()) and r.target_role = target;
$$;
revoke execute on function public.read_roadmap_stages(text) from public, anon;
grant execute on function public.read_roadmap_stages(text) to authenticated;

create function public.save_roadmap_plan(target text, plan jsonb, reset_progress boolean)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  actor uuid := auth.uid();
  previous jsonb;
  result jsonb;
  completion integer;
begin
  if not exists (
    select 1 from public.profiles where id = actor and role = 'student'
    and coalesce(nullif(desired_role, ''), career_goals->>0) = target
  ) then
    raise exception 'The target role is unavailable' using errcode = '42501';
  end if;

  insert into public.student_career_roadmaps (user_id, target_role)
    values (actor, target) on conflict (user_id, target_role) do nothing;
  select stages into previous from public.student_career_roadmaps
    where user_id = actor and target_role = target for update;
  if reset_progress then
    select coalesce(jsonb_agg(jsonb_set(item, '{status}', '"not_started"'::jsonb) order by pos), '[]'::jsonb)
      into result from jsonb_array_elements(previous) with ordinality as stages(item, pos)
      where jsonb_typeof(item) = 'object';
  else
    if jsonb_typeof(plan) is distinct from 'array' or jsonb_array_length(plan) <> 6 then
      raise exception 'A roadmap requires six milestones' using errcode = '22023';
    end if;
    select jsonb_agg(case when saved.item->>'status' = 'completed' then saved.item else next.item end order by next.pos)
    into result
    from jsonb_array_elements(plan) with ordinality as next(item, pos)
    left join jsonb_array_elements(previous) with ordinality as saved(item, pos) on saved.pos = next.pos;
  end if;
  select coalesce(round(100.0 * count(*) filter (where item->>'status' = 'completed') / nullif(count(*), 0)), 0)
    into completion from jsonb_array_elements(result) item;
  update public.student_career_roadmaps
    set stages = result, completion_percentage = completion, updated_at = now()
    where user_id = actor and target_role = target;
  return result;
end;
$$;
revoke execute on function public.save_roadmap_plan(text, jsonb, boolean) from public, anon;
grant execute on function public.save_roadmap_plan(text, jsonb, boolean) to authenticated;
