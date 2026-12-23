#!/bin/sh
set -eu

export LC_ALL=C
cd "$(dirname "$0")/.."

cat <<'SQL'
-- New AlumniPath project bootstrap. The migration chain commits as one transaction.
begin;
select pg_advisory_xact_lock(hashtextextended('alumnipath backend recovery', 0));

do $preflight$
declare
  existing_tables text;
begin
  if to_regclass('auth.users') is null or to_regclass('storage.objects') is null
      or to_regclass('storage.buckets') is null then
    raise exception 'AlumniPath requires a Supabase database with Auth and Storage initialized';
  end if;

  select string_agg(name, ', ' order by name) into existing_tables
  from unnest(array[
    'ai_request_limits', 'career_assistant_conversations', 'career_assistant_messages',
    'companies', 'company_code_redemptions', 'company_verification_codes',
    'conversation_participants', 'conversations', 'event_registrations', 'events',
    'institutions', 'mentorship_connections', 'mentorship_request_history',
    'mentorship_requests', 'messages', 'notifications', 'profile_skills', 'profiles',
    'resume_reviews', 'roadmap_milestones', 'skills', 'student_career_roadmaps',
    'student_resume_reviews', 'user_preferences', 'verification_attempts'
  ]) as expected(name)
  where to_regclass(format('public.%I', name)) is not null;

  if existing_tables is not null then
    raise exception 'AlumniPath tables already exist (%). Reconcile migration history; no changes were applied', existing_tables;
  end if;

  if exists (select 1 from storage.buckets where id in ('avatars', 'resumes')) then
    raise exception 'AlumniPath Storage buckets already exist. Reconcile existing objects; no changes were applied';
  end if;

  if exists (select 1 from pg_trigger
      where tgrelid = 'auth.users'::regclass and tgname = 'on_auth_user_created' and not tgisinternal) then
    raise exception 'An Auth profile trigger already exists. Reconcile it before applying this bootstrap';
  end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = any(array[
      'alumni_directory', 'consume_ai_limit', 'decide_mentorship', 'handle_new_user',
      'handle_updated_at', 'is_conversation_member', 'mark_peer_conversation_read',
      'mentorship_inbox', 'peer_inbox', 'prevent_profile_privilege_escalation',
      'prevent_role_tampering', 'read_roadmap_stages', 'request_mentorship',
      'respect_notification_preferences', 'save_ai_turn', 'save_roadmap_plan',
      'save_workspace_settings', 'search_alumni', 'send_peer_message',
      'sync_profile_skills', 'sync_profile_skills_on_write', 'sync_roadmap_milestones',
      'sync_roadmap_milestones_on_write', 'update_roadmap_stage', 'validate_message_content',
      'verify_and_redeem_company_code'
    ])
  ) then
    raise exception 'AlumniPath functions already exist. Reconcile migration history; no changes were applied';
  end if;

  if exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
      and policyname in ('Public avatar access', 'Authenticated avatar upload',
        'Authenticated avatar update', 'Authenticated resume upload', 'Users can upload own resume',
        'Users can read own resume', 'Upload own avatars', 'Upload own resumes')) then
    raise exception 'AlumniPath Storage policies already exist. Reconcile existing policies before applying this bootstrap';
  end if;
end
$preflight$;
SQL

for migration in supabase/migrations/*.sql; do
  printf '\n-- %s\n' "$migration"
  cat "$migration"
done

printf '\n'
cat supabase/verify-backend.sql
printf '\ncommit;\n'
