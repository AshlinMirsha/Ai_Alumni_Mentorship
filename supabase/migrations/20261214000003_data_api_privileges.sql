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
