import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { validateStudentRegistration, validateAlumniRegistration } from "./validation";
import { safeDestination } from "./destination";
import { appOrigin, sameOrigin } from "./origin";

export async function register(req: Request, role: "student" | "alumni") {
  if (!sameOrigin(req)) return NextResponse.json({ error: "Invalid origin." }, { status: 403 });
  if (!isSupabaseConfigured()) return NextResponse.json({ error: "Registration is unavailable. Configure Supabase." }, { status: 503 });
  const body = await req.json().catch(() => null);
  const validation = role === "alumni" ? validateAlumniRegistration(body) : validateStudentRegistration(body);
  const input = validation.sanitized;
  if (!input) return NextResponse.json({ errors: validation.errors }, { status: 400 });

  const url = new URL("/api/auth/callback", appOrigin(req));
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
    return NextResponse.json({ error: error.status && error.status >= 500
      ? "Registration is temporarily unavailable." : error.message },
    { status: error.status === 429 ? 429 : error.status && error.status >= 500 ? 503 : 400 });
  }
  return NextResponse.json({
    success: true, requiresEmailConfirmation: !data.session, redirectUrl: destination,
  }, { status: 201, headers: { "Cache-Control": "private, no-store" } });
}
