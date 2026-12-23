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

-- supabase/migrations/20261023_initial_auth_profiles.sql
-- ==============================================================================
-- AlumniPath Supabase Authentication & Profile Schema
-- ==============================================================================

-- 1. Create Public Profiles Table linked to Supabase auth.users
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email TEXT NOT NULL,
  full_name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('student', 'alumni')),
  institution TEXT,
  department TEXT,
  academic_year TEXT,
  graduation_year INTEGER,
  "current_role" TEXT,
  current_company TEXT,
  headline TEXT,
  avatar_url TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- Enable Row Level Security (RLS) on public.profiles
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- 2. Row Level Security Policies
-- Authenticated users can view all profiles (needed for student/alumni discovery & networking)
CREATE POLICY "Authenticated users can view profiles"
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (true);

-- Users can insert their own profile
CREATE POLICY "Users can insert their own profile"
  ON public.profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = id);

-- Users can update only their own profile
CREATE POLICY "Users can update their own profile"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- 3. Automatic Profile Creation on Signup via Database Trigger
-- This function runs with SECURITY DEFINER privileges to create the profile row
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.profiles (
    id,
    email,
    full_name,
    role,
    institution,
    department,
    academic_year,
    graduation_year,
    "current_role",
    current_company,
    headline,
    avatar_url
  )
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
    COALESCE(NEW.raw_user_meta_data->>'role', 'student'),
    NEW.raw_user_meta_data->>'institution',
    NEW.raw_user_meta_data->>'department',
    NEW.raw_user_meta_data->>'academic_year',
    NULLIF(NEW.raw_user_meta_data->>'graduation_year', '')::INTEGER,
    NEW.raw_user_meta_data->>'current_role',
    NEW.raw_user_meta_data->>'current_company',
    CASE
      WHEN NEW.raw_user_meta_data->>'role' = 'alumni' THEN
        COALESCE(
          NEW.raw_user_meta_data->>'headline',
          CONCAT_WS(' at ', NULLIF(NEW.raw_user_meta_data->>'current_role', ''), NULLIF(NEW.raw_user_meta_data->>'current_company', ''))
        )
      ELSE
        COALESCE(
          NEW.raw_user_meta_data->>'headline',
          CONCAT_WS(' · ', NULLIF(NEW.raw_user_meta_data->>'academic_year', ''), NULLIF(NEW.raw_user_meta_data->>'department', ''))
        )
    END,
    NEW.raw_user_meta_data->>'avatar_url'
  )
  ON CONFLICT (id) DO UPDATE
  SET
    email = EXCLUDED.email,
    full_name = COALESCE(EXCLUDED.full_name, public.profiles.full_name),
    role = COALESCE(EXCLUDED.role, public.profiles.role),
    updated_at = NOW();

  RETURN NEW;
END;
$$;

-- Trigger definition for auth.users
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- 4. Timestamp auto-update trigger for public.profiles
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS set_profiles_updated_at ON public.profiles;
CREATE TRIGGER set_profiles_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_updated_at();

-- supabase/migrations/20261024_company_codes_and_roles.sql
-- ==============================================================================
-- AlumniPath Backend Architecture: Companies, Verification Codes, Profiles & RLS
-- Migration: 20261024_company_codes_and_roles.sql
-- ==============================================================================

-- 1. Enable required PostgreSQL extensions
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- 2. Companies Table
CREATE TABLE IF NOT EXISTS public.companies (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  domain TEXT,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive', 'suspended')),
  created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- 3. Company Verification Codes Table
-- Stores SHA-256 hashes of codes; raw secret codes are never stored in plaintext
CREATE TABLE IF NOT EXISTS public.company_verification_codes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  code_hash TEXT NOT NULL UNIQUE,
  code_prefix TEXT NOT NULL, -- First 4 characters for identification, e.g. "DDOG-..."
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'expired', 'revoked', 'exhausted')),
  expires_at TIMESTAMPTZ,
  max_uses INTEGER DEFAULT 1 CHECK (max_uses IS NULL OR max_uses > 0),
  uses_count INTEGER NOT NULL DEFAULT 0 CHECK (uses_count >= 0),
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- Index for rapid code lookup
CREATE INDEX IF NOT EXISTS idx_verification_codes_hash ON public.company_verification_codes(code_hash);
CREATE INDEX IF NOT EXISTS idx_verification_codes_company ON public.company_verification_codes(company_id);

-- 4. User Profiles Table
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email TEXT NOT NULL,
  full_name TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'student' CHECK (role IN ('student', 'alumni', 'admin')),
  institution TEXT,
  department TEXT,
  academic_year TEXT,
  graduation_year INTEGER,
  "current_role" TEXT,
  current_company TEXT,
  company_id UUID REFERENCES public.companies(id) ON DELETE SET NULL,
  verification_status TEXT NOT NULL DEFAULT 'unverified' CHECK (verification_status IN ('unverified', 'pending', 'verified', 'rejected')),
  verified_at TIMESTAMPTZ,
  verified_by_code_id UUID REFERENCES public.company_verification_codes(id) ON DELETE SET NULL,
  headline TEXT,
  avatar_url TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS verification_status text NOT NULL DEFAULT 'unverified' CHECK (verification_status IN ('unverified', 'pending', 'verified', 'rejected')),
  ADD COLUMN IF NOT EXISTS verified_at timestamptz,
  ADD COLUMN IF NOT EXISTS verified_by_code_id uuid REFERENCES public.company_verification_codes(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_profiles_role ON public.profiles(role);
CREATE INDEX IF NOT EXISTS idx_profiles_company ON public.profiles(company_id);

-- 5. Company Code Redemptions Table (Audit log of redemptions)
CREATE TABLE IF NOT EXISTS public.company_code_redemptions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code_id UUID NOT NULL REFERENCES public.company_verification_codes(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  company_id UUID NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  ip_hash TEXT,
  redeemed_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
  CONSTRAINT unique_user_code_redemption UNIQUE(code_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_redemptions_user ON public.company_code_redemptions(user_id);
CREATE INDEX IF NOT EXISTS idx_redemptions_code ON public.company_code_redemptions(code_id);

-- 6. Verification Attempts Log (For rate limiting and brute force defense)
CREATE TABLE IF NOT EXISTS public.verification_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ip_hash TEXT NOT NULL,
  code_prefix TEXT,
  success BOOLEAN NOT NULL DEFAULT FALSE,
  attempted_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_verification_attempts_ip_time ON public.verification_attempts(ip_hash, attempted_at);

-- ==============================================================================
-- Triggers and Security Functions
-- ==============================================================================

-- 7. Timestamp Update Function
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS set_companies_updated_at ON public.companies;
CREATE TRIGGER set_companies_updated_at
  BEFORE UPDATE ON public.companies
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS set_codes_updated_at ON public.company_verification_codes;
CREATE TRIGGER set_codes_updated_at
  BEFORE UPDATE ON public.company_verification_codes
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS set_profiles_updated_at ON public.profiles;
CREATE TRIGGER set_profiles_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_updated_at();

-- 8. Prevent Privilege Escalation Trigger
-- Ordinary authenticated users cannot update their own 'role', 'company_id',
-- 'verification_status', or 'verified_at' fields. Only service_role or security definer
-- functions can modify these columns.
CREATE OR REPLACE FUNCTION public.prevent_profile_privilege_escalation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Allow service_role to update any field
  IF (auth.jwt() ->> 'role' = 'service_role') OR (session_user = 'postgres') THEN
    RETURN NEW;
  END IF;

  -- Block ordinary users from altering role or verification fields
  IF (OLD.role IS DISTINCT FROM NEW.role) THEN
    RAISE EXCEPTION 'Unauthorized: Users cannot alter their own account role.';
  END IF;

  IF (OLD.verification_status IS DISTINCT FROM NEW.verification_status) THEN
    RAISE EXCEPTION 'Unauthorized: Users cannot alter their own verification status.';
  END IF;

  IF (OLD.company_id IS DISTINCT FROM NEW.company_id) THEN
    RAISE EXCEPTION 'Unauthorized: Users cannot alter their own verified company association.';
  END IF;

  IF (OLD.verified_at IS DISTINCT FROM NEW.verified_at) THEN
    RAISE EXCEPTION 'Unauthorized: Users cannot alter verification timestamps.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_profile_privilege_escalation ON public.profiles;
CREATE TRIGGER trg_prevent_profile_privilege_escalation
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_profile_privilege_escalation();

-- 9. Automatic Profile Creation on Supabase Auth Signup (Default: Student, Unverified)
-- Even if an applicant passes 'role': 'alumni' in client metadata, the database trigger
-- enforces 'student' until company-code verification is successfully completed!
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.profiles (
    id,
    email,
    full_name,
    role,
    institution,
    department,
    academic_year,
    graduation_year,
    "current_role",
    current_company,
    headline,
    verification_status
  )
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
    -- Security rule: Default role is ALWAYS 'student' unless assigned by trusted backend service role
    COALESCE(
      CASE WHEN (auth.jwt() ->> 'role' = 'service_role') THEN NEW.raw_user_meta_data->>'role' ELSE NULL END,
      'student'
    ),
    NEW.raw_user_meta_data->>'institution',
    NEW.raw_user_meta_data->>'department',
    NEW.raw_user_meta_data->>'academic_year',
    NULLIF(NEW.raw_user_meta_data->>'graduation_year', '')::INTEGER,
    NEW.raw_user_meta_data->>'current_role',
    NEW.raw_user_meta_data->>'current_company',
    COALESCE(
      NEW.raw_user_meta_data->>'headline',
      CONCAT_WS(' · ', NULLIF(NEW.raw_user_meta_data->>'academic_year', ''), NULLIF(NEW.raw_user_meta_data->>'department', ''))
    ),
    'unverified'
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- 10. Atomic Company Code Redemption & Alumni Promotion Function
-- This function runs with SECURITY DEFINER privileges to atomically:
-- 1) Lock the code row using SELECT ... FOR UPDATE
-- 2) Validate status, expiration, and remaining usage
-- 3) Increment usage count and update status if exhausted
-- 4) Record redemption audit log
-- 5) Promote user profile to 'alumni' with 'verified' status
CREATE OR REPLACE FUNCTION public.verify_and_redeem_company_code(
  p_user_id UUID,
  p_code_hash TEXT,
  p_company_name TEXT DEFAULT NULL,
  p_ip_hash TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_code RECORD;
  v_company RECORD;
  v_user_profile RECORD;
BEGIN
  -- 1. Verify user profile exists
  SELECT * INTO v_user_profile FROM public.profiles WHERE id = p_user_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'User profile not found.');
  END IF;

  -- 2. Lock the verification code record for update to prevent concurrent race conditions
  SELECT c.*, comp.name AS company_name, comp.status AS comp_status
  INTO v_code
  FROM public.company_verification_codes c
  JOIN public.companies comp ON comp.id = c.company_id
  WHERE c.code_hash = p_code_hash
  FOR UPDATE OF c;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invalid company verification code.');
  END IF;

  -- 3. Check code status
  IF v_code.status <> 'active' THEN
    RETURN jsonb_build_object('success', false, 'error', 'This verification code is ' || v_code.status || '.');
  END IF;

  -- 4. Check company status
  IF v_code.comp_status <> 'active' THEN
    RETURN jsonb_build_object('success', false, 'error', 'The associated company is not currently active.');
  END IF;

  -- 5. Check expiration
  IF v_code.expires_at IS NOT NULL AND v_code.expires_at < NOW() THEN
    UPDATE public.company_verification_codes SET status = 'expired' WHERE id = v_code.id;
    RETURN jsonb_build_object('success', false, 'error', 'This company verification code has expired.');
  END IF;

  -- 6. Check usage limit
  IF v_code.max_uses IS NOT NULL AND v_code.uses_count >= v_code.max_uses THEN
    UPDATE public.company_verification_codes SET status = 'exhausted' WHERE id = v_code.id;
    RETURN jsonb_build_object('success', false, 'error', 'This company verification code has reached its maximum usage limit.');
  END IF;

  -- 7. Check if user already redeemed this code
  IF EXISTS (SELECT 1 FROM public.company_code_redemptions WHERE code_id = v_code.id AND user_id = p_user_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'You have already redeemed this company code.');
  END IF;

  -- 8. Atomically increment usage
  UPDATE public.company_verification_codes
  SET
    uses_count = uses_count + 1,
    status = CASE
      WHEN max_uses IS NOT NULL AND (uses_count + 1) >= max_uses THEN 'exhausted'
      ELSE 'active'
    END
  WHERE id = v_code.id;

  -- 9. Insert redemption audit log
  INSERT INTO public.company_code_redemptions (code_id, user_id, company_id, ip_hash)
  VALUES (v_code.id, p_user_id, v_code.company_id, p_ip_hash);

  -- 10. Update user profile with trusted Alumni role and verified status
  UPDATE public.profiles
  SET
    role = 'alumni',
    company_id = v_code.company_id,
    current_company = COALESCE(NULLIF(p_company_name, ''), v_code.company_name),
    verification_status = 'verified',
    verified_at = NOW(),
    verified_by_code_id = v_code.id,
    headline = COALESCE(headline, 'Alumni Mentor at ' || v_code.company_name)
  WHERE id = p_user_id;

  RETURN jsonb_build_object(
    'success', true,
    'company_id', v_code.company_id,
    'company_name', v_code.company_name,
    'verified_at', NOW()
  );
END;
$$;

-- ==============================================================================
-- Row Level Security (RLS) Configuration
-- ==============================================================================

ALTER TABLE public.companies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_verification_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_code_redemptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.verification_attempts ENABLE ROW LEVEL SECURITY;

-- 11. Companies Policies
-- Authenticated users can view active companies (needed for discovery & autocomplete)
CREATE POLICY "Anyone can view active companies"
  ON public.companies
  FOR SELECT
  TO authenticated, anon
  USING (status = 'active');

-- Only service_role or admin can manage companies
CREATE POLICY "Admins can manage companies"
  ON public.companies
  FOR ALL
  TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
  );

-- 12. Company Verification Codes Policies
-- SECURITY REQUIREMENT: Ordinary users must NEVER query company verification codes directly
CREATE POLICY "Admins can view verification codes"
  ON public.company_verification_codes
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
  );

CREATE POLICY "Admins can manage verification codes"
  ON public.company_verification_codes
  FOR ALL
  TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
  );

-- 13. Company Code Redemptions Policies
-- Users can view their own redemptions
CREATE POLICY "Users can view their own redemptions"
  ON public.company_code_redemptions
  FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

CREATE POLICY "Admins can view all redemptions"
  ON public.company_code_redemptions
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
  );

-- 14. Profiles Policies
-- Authenticated users can view profiles
DROP POLICY IF EXISTS "Authenticated users can view profiles" ON public.profiles;
CREATE POLICY "Authenticated users can view profiles"
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (true);

-- Users can insert their own profile
DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
CREATE POLICY "Users can insert their own profile"
  ON public.profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = id);

-- Users can update non-privileged fields on their own profile
DROP POLICY IF EXISTS "Users can update their own profile" ON public.profiles;
CREATE POLICY "Users can update their own profile"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- 15. Verification Attempts Policies
-- Only service_role and admins can view verification attempt logs
CREATE POLICY "Admins can view verification attempts"
  ON public.verification_attempts
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
  );

-- ==============================================================================
-- Initial Seed Data: Participating Companies & Verification Codes
-- ==============================================================================

-- supabase/migrations/20261024_student_profile_features.sql
-- ==============================================================================
-- AlumniPath Additive Migration: Dynamic Student Profile Schema
-- Migration: 20261024_student_profile_features.sql
-- ==============================================================================
-- Safe, non-destructive migration that adds fully dynamic student profile columns.
-- No hardcoded data. All existing tables, columns, records, and policies are strictly preserved.

-- 1. Add Dynamic Student Profile Columns to public.profiles
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS bio TEXT,
  ADD COLUMN IF NOT EXISTS degree TEXT,
  ADD COLUMN IF NOT EXISTS desired_role TEXT,
  ADD COLUMN IF NOT EXISTS preferred_location TEXT,
  ADD COLUMN IF NOT EXISTS internship_interest TEXT,
  ADD COLUMN IF NOT EXISTS current_activities JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS technical_skills JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS interests JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS github_url TEXT,
  ADD COLUMN IF NOT EXISTS linkedin_url TEXT,
  ADD COLUMN IF NOT EXISTS portfolio_url TEXT,
  ADD COLUMN IF NOT EXISTS leetcode_url TEXT,
  ADD COLUMN IF NOT EXISTS other_links JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS projects JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS target_companies JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS career_goals JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS achievements JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS education JSONB DEFAULT '{}'::jsonb;

-- 2. Indexes for efficient lookup
CREATE INDEX IF NOT EXISTS idx_profiles_github ON public.profiles(github_url) WHERE github_url IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_profiles_desired_role ON public.profiles(desired_role) WHERE desired_role IS NOT NULL;

-- 3. Row Level Security Policies for profiles table (if not already existing)
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'Public profiles read'
  ) THEN
    CREATE POLICY "Public profiles read"
      ON public.profiles FOR SELECT
      TO authenticated
      USING (true);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'Users can insert own profile'
  ) THEN
    CREATE POLICY "Users can insert own profile"
      ON public.profiles FOR INSERT
      TO authenticated
      WITH CHECK (auth.uid() = id);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'Users can update own profile'
  ) THEN
    CREATE POLICY "Users can update own profile"
      ON public.profiles FOR UPDATE
      TO authenticated
      USING (auth.uid() = id)
      WITH CHECK (auth.uid() = id);
  END IF;
END $$;

-- 4. Supabase Storage: Avatars bucket for profile picture uploads
INSERT INTO storage.buckets (id, name, public)
VALUES ('avatars', 'avatars', true)
ON CONFLICT (id) DO UPDATE SET public = true;

-- 5. Storage Security Policies for Avatars
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'Public avatar access'
  ) THEN
    CREATE POLICY "Public avatar access"
      ON storage.objects FOR SELECT
      USING (bucket_id = 'avatars');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'Authenticated avatar upload'
  ) THEN
    CREATE POLICY "Authenticated avatar upload"
      ON storage.objects FOR INSERT
      TO authenticated
      WITH CHECK (bucket_id = 'avatars');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'Authenticated avatar update'
  ) THEN
    CREATE POLICY "Authenticated avatar update"
      ON storage.objects FOR UPDATE
      TO authenticated
      USING (bucket_id = 'avatars');
  END IF;
END $$;

-- supabase/migrations/20261025_ai_career_assistant.sql
-- ==============================================================================
-- AlumniPath Additive Migration: AI Career Assistant & Career Services Schema
-- Migration: 20261025_ai_career_assistant.sql
-- ==============================================================================
-- Safe, non-destructive migration adding tables and policies for AI Career Assistant,
-- roadmaps, skill gaps, and secure resume reviews.
-- Strictly preserves all existing tables, profiles, and columns.

-- 1. Career Assistant Conversations
CREATE TABLE IF NOT EXISTS public.career_assistant_conversations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title TEXT DEFAULT 'Career Advisory Chat',
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_career_conv_user ON public.career_assistant_conversations(user_id);

-- 2. Career Assistant Messages
CREATE TABLE IF NOT EXISTS public.career_assistant_messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id UUID REFERENCES public.career_assistant_conversations(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role TEXT NOT NULL CHECK (role IN ('user', 'assistant', 'system')),
  content TEXT NOT NULL,
  suggestions JSONB DEFAULT '[]'::jsonb,
  suggested_actions JSONB DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_career_msg_conv ON public.career_assistant_messages(conversation_id);
CREATE INDEX IF NOT EXISTS idx_career_msg_user ON public.career_assistant_messages(user_id);

-- 3. Student Career Roadmaps (Personalized Track & Progress)
CREATE TABLE IF NOT EXISTS public.student_career_roadmaps (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  target_role TEXT NOT NULL,
  stages JSONB NOT NULL DEFAULT '[]'::jsonb,
  completion_percentage INT DEFAULT 0,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  CONSTRAINT uq_student_roadmap_role UNIQUE(user_id, target_role)
);

CREATE INDEX IF NOT EXISTS idx_student_roadmaps_user ON public.student_career_roadmaps(user_id);

-- 4. Student Resume Reviews
CREATE TABLE IF NOT EXISTS public.student_resume_reviews (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  file_name TEXT NOT NULL,
  file_size TEXT NOT NULL,
  target_role TEXT NOT NULL,
  review_data JSONB NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_resume_reviews_user ON public.student_resume_reviews(user_id);

-- 5. Row Level Security Policies (Ensure absolute privacy between students)
ALTER TABLE public.career_assistant_conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.career_assistant_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_career_roadmaps ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_resume_reviews ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  -- Conversations RLS
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'career_assistant_conversations' AND policyname = 'Users can view own conversations') THEN
    CREATE POLICY "Users can view own conversations" ON public.career_assistant_conversations
      FOR SELECT TO authenticated USING (auth.uid() = user_id);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'career_assistant_conversations' AND policyname = 'Users can insert own conversations') THEN
    CREATE POLICY "Users can insert own conversations" ON public.career_assistant_conversations
      FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'career_assistant_conversations' AND policyname = 'Users can delete own conversations') THEN
    CREATE POLICY "Users can delete own conversations" ON public.career_assistant_conversations
      FOR DELETE TO authenticated USING (auth.uid() = user_id);
  END IF;

  -- Messages RLS
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'career_assistant_messages' AND policyname = 'Users can view own messages') THEN
    CREATE POLICY "Users can view own messages" ON public.career_assistant_messages
      FOR SELECT TO authenticated USING (auth.uid() = user_id);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'career_assistant_messages' AND policyname = 'Users can insert own messages') THEN
    CREATE POLICY "Users can insert own messages" ON public.career_assistant_messages
      FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
  END IF;

  -- Roadmaps RLS
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'student_career_roadmaps' AND policyname = 'Users can view own roadmaps') THEN
    CREATE POLICY "Users can view own roadmaps" ON public.student_career_roadmaps
      FOR SELECT TO authenticated USING (auth.uid() = user_id);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'student_career_roadmaps' AND policyname = 'Users can insert own roadmaps') THEN
    CREATE POLICY "Users can insert own roadmaps" ON public.student_career_roadmaps
      FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'student_career_roadmaps' AND policyname = 'Users can update own roadmaps') THEN
    CREATE POLICY "Users can update own roadmaps" ON public.student_career_roadmaps
      FOR UPDATE TO authenticated USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
  END IF;

  -- Resume Reviews RLS
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'student_resume_reviews' AND policyname = 'Users can view own resume reviews') THEN
    CREATE POLICY "Users can view own resume reviews" ON public.student_resume_reviews
      FOR SELECT TO authenticated USING (auth.uid() = user_id);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'student_resume_reviews' AND policyname = 'Users can insert own resume reviews') THEN
    CREATE POLICY "Users can insert own resume reviews" ON public.student_resume_reviews
      FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
  END IF;
END $$;

-- 6. Supabase Storage: Private resumes bucket
INSERT INTO storage.buckets (id, name, public)
VALUES ('resumes', 'resumes', false)
ON CONFLICT (id) DO UPDATE SET public = false;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'Users can upload own resume') THEN
    CREATE POLICY "Users can upload own resume" ON storage.objects
      FOR INSERT TO authenticated WITH CHECK (bucket_id = 'resumes' AND (storage.foldername(name))[1] = auth.uid()::text);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'Users can read own resume') THEN
    CREATE POLICY "Users can read own resume" ON storage.objects
      FOR SELECT TO authenticated USING (bucket_id = 'resumes' AND (storage.foldername(name))[1] = auth.uid()::text);
  END IF;
END $$;

-- supabase/migrations/20261025_alumni_profile_features.sql
-- ==============================================================================
-- AlumniPath Additive Migration: Dynamic Alumni Professional Profile Schema
-- Migration: 20261025_alumni_profile_features.sql
-- ==============================================================================
-- Safe, non-destructive migration that adds fully dynamic alumni professional profile columns.
-- No hardcoded data. All existing tables, columns, records, and policies are strictly preserved.

-- 1. Add Dynamic Alumni Profile Columns to public.profiles
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS city TEXT,
  ADD COLUMN IF NOT EXISTS specializations JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS current_employment JSONB DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS work_experience JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS internships JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS career_journey JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS mentorship_interests JSONB DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS skills_detailed JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS certifications JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS detailed_education JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS other_professional_links JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS specialization_details JSONB DEFAULT '{}'::jsonb;

-- 2. Indexes for efficient lookup
CREATE INDEX IF NOT EXISTS idx_profiles_city ON public.profiles(city) WHERE city IS NOT NULL;

-- 3. Row Level Security verification for profiles table
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'Public profiles read'
  ) THEN
    CREATE POLICY "Public profiles read"
      ON public.profiles FOR SELECT
      TO authenticated
      USING (true);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'Users can insert own profile'
  ) THEN
    CREATE POLICY "Users can insert own profile"
      ON public.profiles FOR INSERT
      TO authenticated
      WITH CHECK (auth.uid() = id);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'Users can update own profile'
  ) THEN
    CREATE POLICY "Users can update own profile"
      ON public.profiles FOR UPDATE
      TO authenticated
      USING (auth.uid() = id)
      WITH CHECK (auth.uid() = id);
  END IF;
END $$;

-- supabase/migrations/20261026000001_initial_schema.sql
-- ====================================================================
-- AlumniPath Initial Schema & Security Configuration
-- ====================================================================

-- Enable necessary extensions
create extension if not exists "uuid-ossp";

-- 1. PROFILES TABLE (Public user profile synced with auth.users)
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  email text not null,
  full_name text,
  role text not null check (role in ('student', 'alumni', 'admin')),
  avatar_url text,
  headline text,
  bio text,
  university text,
  major text,
  graduation_year integer,
  current_company text,
  current_title text,
  location text,
  linkedin_url text,
  github_url text,
  skills text[] default '{}',
  interests text[] default '{}',
  career_goals text,
  years_experience integer default 0,
  is_verified boolean default false,
  available_for_mentorship boolean default true,
  created_at timestamptz default timezone('utc'::text, now()) not null,
  updated_at timestamptz default timezone('utc'::text, now()) not null
);

-- 2. MENTORSHIP REQUESTS TABLE
create table if not exists public.mentorship_requests (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  alumni_id uuid not null references public.profiles(id) on delete cascade,
  status text not null check (status in ('pending', 'accepted', 'declined', 'completed')) default 'pending',
  topic text not null,
  message text not null,
  scheduled_at timestamptz,
  created_at timestamptz default timezone('utc'::text, now()) not null,
  updated_at timestamptz default timezone('utc'::text, now()) not null
);

-- 3. CHAT CONVERSATIONS & MESSAGES
create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  title text,
  conversation_type text not null check (conversation_type in ('peer', 'ai_assistant')) default 'peer',
  created_by uuid references public.profiles(id) on delete cascade,
  created_at timestamptz default timezone('utc'::text, now()) not null,
  updated_at timestamptz default timezone('utc'::text, now()) not null
);

create table if not exists public.conversation_participants (
  conversation_id uuid references public.conversations(id) on delete cascade,
  profile_id uuid references public.profiles(id) on delete cascade,
  joined_at timestamptz default timezone('utc'::text, now()) not null,
  primary key (conversation_id, profile_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid references public.profiles(id) on delete set null,
  role text not null check (role in ('user', 'assistant', 'system')) default 'user',
  content text not null,
  model_used text,
  reasoning_content text,
  metadata jsonb default '{}'::jsonb,
  created_at timestamptz default timezone('utc'::text, now()) not null
);

-- 4. RESUME REVIEWS TABLE
create table if not exists public.resume_reviews (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete cascade,
  file_name text not null,
  file_size text,
  target_role text not null,
  overall_score integer not null,
  ats_score integer not null,
  summary text not null,
  skills_identified jsonb not null default '{}'::jsonb,
  strengths text[] default '{}',
  areas_to_improve jsonb not null default '[]'::jsonb,
  project_suggestions jsonb not null default '[]'::jsonb,
  recommended_next_steps jsonb not null default '[]'::jsonb,
  created_at timestamptz default timezone('utc'::text, now()) not null
);

-- 5. ROW LEVEL SECURITY (RLS) POLICIES
alter table public.profiles enable row level security;
alter table public.mentorship_requests enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_participants enable row level security;
alter table public.messages enable row level security;
alter table public.resume_reviews enable row level security;

-- Profiles Policies
create policy "Public profiles are viewable by authenticated users"
  on public.profiles for select
  to authenticated
  using (true);

drop policy if exists "Users can insert their own profile" on public.profiles;
create policy "Users can insert their own profile"
  on public.profiles for insert
  to authenticated
  with check (auth.uid() = id);

drop policy if exists "Users can update their own profile" on public.profiles;
create policy "Users can update their own profile"
  on public.profiles for update
  to authenticated
  using (auth.uid() = id);

-- Mentorship Requests Policies
create policy "Users can view their own mentorship requests as student or alumni"
  on public.mentorship_requests for select
  to authenticated
  using (auth.uid() = student_id or auth.uid() = alumni_id);

create policy "Students can create mentorship requests"
  on public.mentorship_requests for insert
  to authenticated
  with check (auth.uid() = student_id);

create policy "Participants can update their mentorship requests"
  on public.mentorship_requests for update
  to authenticated
  using (auth.uid() = student_id or auth.uid() = alumni_id);

-- Conversations Policies
create policy "Participants can view their conversations"
  on public.conversations for select
  to authenticated
  using (
    id in (
      select conversation_id from public.conversation_participants
      where profile_id = auth.uid()
    ) or created_by = auth.uid()
  );

create policy "Authenticated users can create conversations"
  on public.conversations for insert
  to authenticated
  with check (auth.uid() = created_by);

-- Messages Policies
create policy "Participants can view messages in their conversations"
  on public.messages for select
  to authenticated
  using (
    conversation_id in (
      select id from public.conversations
      where created_by = auth.uid()
      union
      select conversation_id from public.conversation_participants
      where profile_id = auth.uid()
    )
  );

create policy "Participants can insert messages"
  on public.messages for insert
  to authenticated
  with check (
    conversation_id in (
      select id from public.conversations
      where created_by = auth.uid()
      union
      select conversation_id from public.conversation_participants
      where profile_id = auth.uid()
    )
  );

-- Resume Reviews Policies
create policy "Users can view their own resume reviews"
  on public.resume_reviews for select
  to authenticated
  using (auth.uid() = user_id);

create policy "Users can insert their own resume reviews"
  on public.resume_reviews for insert
  to authenticated
  with check (auth.uid() = user_id or user_id is null);

-- Automatically handle user profile creation on auth.users signup
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (
    id,
    email,
    full_name,
    role,
    avatar_url,
    university,
    major,
    graduation_year,
    current_company,
    current_title
  )
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)),
    coalesce(new.raw_user_meta_data->>'role', 'student'),
    new.raw_user_meta_data->>'avatar_url',
    new.raw_user_meta_data->>'university',
    new.raw_user_meta_data->>'major',
    (new.raw_user_meta_data->>'graduation_year')::integer,
    new.raw_user_meta_data->>'current_company',
    new.raw_user_meta_data->>'current_title'
  );
  return new;
end;
$$ language plpgsql security definer set search_path = '';

-- Trigger to execute on signup
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();


-- supabase/migrations/20261026000002_security_hardening.sql
-- ====================================================================
-- AlumniPath Security Hardening & Strict Role-Based Access Controls
-- ====================================================================

-- 1. Ensure RLS is active on all public application tables
alter table public.profiles enable row level security;
alter table public.mentorship_requests enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_participants enable row level security;
alter table public.messages enable row level security;
alter table public.resume_reviews enable row level security;

-- 2. Prevent role escalation: Authenticated users can NOT change their own role once assigned
create or replace function public.prevent_role_tampering()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if session_user = 'postgres' or (auth.jwt() ->> 'role' = 'service_role') then
    return new;
  end if;
  if old.role is not null and new.role is distinct from old.role then
    raise exception 'Permission denied: User role cannot be altered directly.';
  end if;
  return new;
end;
$$;

drop trigger if exists check_role_tampering on public.profiles;
create trigger check_role_tampering
  before update on public.profiles
  for each row execute procedure public.prevent_role_tampering();

-- 3. Messages sanitization & validation
create or replace function public.validate_message_content()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if length(trim(new.content)) = 0 then
    raise exception 'Message content cannot be empty.';
  end if;
  if length(new.content) > 10000 then
    raise exception 'Message content exceeds maximum allowed length (10,000 characters).';
  end if;
  return new;
end;
$$;

drop trigger if exists check_message_content on public.messages;
create trigger check_message_content
  before insert or update on public.messages
  for each row execute procedure public.validate_message_content();


-- supabase/migrations/20261214000001_authenticated_workspace.sql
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

-- supabase/migrations/20261214000002_mentorship_and_messages.sql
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

-- supabase/migrations/20261214000003_data_api_privileges.sql
-- Supabase projects may have no default Data API table grants.
-- RLS still enforces ownership and membership on every authenticated query.
revoke all privileges on table public.profiles, public.user_preferences, public.events,
  public.event_registrations, public.notifications, public.mentorship_requests,
  public.mentorship_request_history, public.mentorship_connections, public.conversations,
  public.conversation_participants, public.messages, public.student_career_roadmaps,
  public.career_assistant_conversations, public.career_assistant_messages,
  public.student_resume_reviews, public.resume_reviews, public.ai_request_limits,
  public.company_verification_codes, public.company_code_redemptions, public.verification_attempts
  from public, anon, authenticated;

grant select on table public.profiles, public.events, public.notifications,
  public.mentorship_requests, public.mentorship_request_history, public.mentorship_connections,
  public.conversations, public.conversation_participants, public.messages,
  public.career_assistant_conversations, public.career_assistant_messages, public.student_resume_reviews
  to authenticated;
grant select, insert, update on table public.user_preferences, public.student_career_roadmaps
  to authenticated;
grant select, insert, delete on table public.event_registrations to authenticated;
grant select on table public.companies to authenticated;
grant update (
  full_name, department, academic_year, institution, graduation_year, headline, bio, desired_role,
  technical_skills, interests, career_goals, profile_visibility, available_for_mentorship, show_linkedin
) on table public.profiles to authenticated;
grant update (read_at) on table public.notifications to authenticated;

grant select, update on table public.profiles to service_role;
grant select, insert, update on table public.companies, public.company_verification_codes,
  public.career_assistant_conversations, public.ai_request_limits to service_role;
grant select, insert on table public.career_assistant_messages, public.student_resume_reviews to service_role;
grant select, insert, update, delete on table public.events to service_role;

-- Trigger functions execute via the trigger, with the owner managing their definition.
revoke execute on function public.handle_new_user(), public.prevent_role_tampering(),
  public.validate_message_content(), public.respect_notification_preferences()
  from public, anon, authenticated;

-- supabase/migrations/20261214000004_skills_and_milestones.sql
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

-- supabase/migrations/20261214000005_legacy_mentorship_history.sql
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

commit;
