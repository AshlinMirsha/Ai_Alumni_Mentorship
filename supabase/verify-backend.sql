-- Read-only verification. The bootstrap runs these checks before committing.
do $verification$
declare
  missing_or_unsecured text;
begin
  select string_agg(expected.name, ', ' order by expected.name)
  into missing_or_unsecured
  from unnest(array[
    'ai_request_limits', 'career_assistant_conversations', 'career_assistant_messages',
    'companies', 'company_code_redemptions', 'company_verification_codes',
    'conversation_participants', 'conversations', 'event_registrations', 'events',
    'institutions', 'mentorship_connections', 'mentorship_request_history',
    'mentorship_requests', 'messages', 'notifications', 'profile_skills', 'profiles',
    'resume_reviews', 'roadmap_milestones', 'skills', 'student_career_roadmaps',
    'student_resume_reviews', 'user_preferences', 'verification_attempts'
  ]) as expected(name)
  left join pg_class as app_table
    on app_table.oid = to_regclass(format('public.%I', expected.name))
  where app_table.oid is null or not app_table.relrowsecurity;

  if missing_or_unsecured is not null then
    raise exception 'Missing tables or RLS: %', missing_or_unsecured;
  end if;

  if not exists (
    select 1 from pg_trigger
    where tgrelid = 'auth.users'::regclass and tgname = 'on_auth_user_created'
      and tgfoid = 'public.handle_new_user()'::regprocedure and tgenabled in ('O', 'A')
  ) then
    raise exception 'Auth profile creation trigger is missing or disabled';
  end if;

  if exists (
    select 1 from auth.users as account
    left join public.profiles as profile on profile.id = account.id
    where account.email is not null and profile.id is null
  ) then
    raise exception 'Some email accounts have no application profile';
  end if;

  if exists (
    select 1 from public.profiles
    where role not in ('student', 'alumni', 'admin')
  ) then
    raise exception 'A profile has an unsupported role';
  end if;

  if not has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      or has_table_privilege('anon', 'public.profiles', 'SELECT')
      or has_column_privilege('authenticated', 'public.profiles', 'role', 'UPDATE') then
    raise exception 'Application profile grants do not match the Auth policy';
  end if;

  if not exists (select 1 from storage.buckets where id = 'avatars' and public)
      or not exists (select 1 from storage.buckets where id = 'resumes' and not public)
      or not exists (
        select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
          and policyname = 'Public avatar access' and cmd = 'SELECT'
      )
      or not exists (
        select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
          and policyname = 'Upload own avatars' and cmd = 'INSERT'
      )
      or not exists (
        select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
          and policyname = 'Users can upload own resume' and cmd = 'INSERT'
      )
      or not exists (
        select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
          and policyname = 'Users can read own resume' and cmd = 'SELECT'
      ) then
    raise exception 'Application Storage buckets or avatar upload policy are missing';
  end if;

  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') and (
    select count(*) from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public'
      and tablename in ('messages', 'conversation_participants', 'notifications')
  ) <> 3 then
    raise exception 'Workspace tables are missing from the Supabase Realtime publication';
  end if;
end
$verification$;

select 'AlumniPath backend verification passed' as result;
