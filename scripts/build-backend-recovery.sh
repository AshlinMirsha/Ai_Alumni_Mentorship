#!/bin/sh
set -eu

export LC_ALL=C
cd "$(dirname "$0")/.."

cat <<'SQL'
-- New AlumniPath project bootstrap. The migration chain commits as one transaction.
begin;
select pg_advisory_xact_lock(hashtextextended('alumnipath backend recovery', 0));

do $preflight$
begin
  if to_regclass('auth.users') is null or to_regclass('storage.objects') is null
      or to_regclass('storage.buckets') is null then
    raise exception 'AlumniPath requires a Supabase database with Auth and Storage initialized';
  end if;
  if to_regclass('public.profiles') is not null or exists (
    select 1 from storage.buckets where id in ('avatars', 'resumes')
  ) then
    raise exception 'AlumniPath objects already exist. Reconcile migration history before applying changes';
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
