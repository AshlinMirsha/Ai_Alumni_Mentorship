import { NextResponse } from "next/server";
import { isAuthRetryableFetchError } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { validateStudentRegistration, validateAlumniRegistration } from "./validation";
import { safeDestination } from "./destination";
import { mutationOrigin } from "./origin";

export async function register(req: Request, role: "student" | "alumni") {
  const origin = mutationOrigin(req);
  if (!origin) return NextResponse.json({ error: "Invalid origin." }, { status: 403 });
  if (!isSupabaseConfigured()) return NextResponse.json({ error: "Registration is unavailable. Configure Supabase." }, { status: 503 });
  const body = await req.json().catch(() => null);
  const validation = role === "alumni" ? validateAlumniRegistration(body) : validateStudentRegistration(body);
  const input = validation.sanitized;
  if (!input) return NextResponse.json({ errors: validation.errors }, { status: 400 });

  const url = new URL("/api/auth/callback", origin);
  const destination = safeDestination(body.next) ?? (role === "alumni" ? "/alumni-dashboard" : "/dashboard");
  url.searchParams.set("next", destination);
  const supabase = await createClient();
  const { data, error } = await supabase.auth.signUp({
    email: input.email,
    password: input.password,
    options: {
      emailRedirectTo: url.toString(),
      data: {
        role, full_name: input.fullName, institution: input.institution,
        ...("department" in input
          ? { department: input.department, academic_year: input.academicYear }
          : { current_role: input.currentRole, current_company: input.currentCompany, graduation_year: input.graduationYear }),
      },
    },
  });
  if (error) {
    if (error.code === "over_email_send_rate_limit") {
      return NextResponse.json({
        error: "The confirmation email limit has been reached. Please try signing up again later.",
      }, { status: 429 });
    }
    if (isAuthRetryableFetchError(error) || (error.status ?? 0) >= 500) {
      return NextResponse.json({ error: "Registration is temporarily unavailable. Please try again later." }, { status: 503 });
    }
    return NextResponse.json({ error: error.message }, { status: error.status === 429 ? 429 : 400 });
  }
  // Supabase intentionally returns an obfuscated user with no identities when
  // email enumeration protection is enabled and the address already exists.
  // Treating that response as a successful registration falsely tells users
  // that their submitted password was saved, although no new Auth user exists.
  if (data.user && data.user.identities?.length === 0) {
    return NextResponse.json({
      error: "An account may already exist with this email. Please sign in or recover your account.",
      code: "ACCOUNT_ALREADY_EXISTS",
    }, { status: 409, headers: { "Cache-Control": "private, no-store" } });
  }
  return NextResponse.json({
    success: true, requiresEmailConfirmation: !data.session, redirectUrl: destination,
  }, { status: 201, headers: { "Cache-Control": "private, no-store" } });
}
