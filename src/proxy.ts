import { createServerClient } from "@supabase/ssr";
import { NextRequest, NextResponse } from "next/server";
import { loginDestination, safeDestination } from "@/lib/auth/destination";
import { isSupabaseConfigured, supabaseKey, supabaseUrl } from "@/lib/supabase/config";

export async function proxy(request: NextRequest) {
  let response = NextResponse.next({ request });
  const next = safeDestination(request.nextUrl.pathname + request.nextUrl.search) ?? request.nextUrl.pathname;
  if (isSupabaseConfigured() && request.cookies.getAll().some(({ name }) => /^sb-.+-auth-token(?:\.\d+)?$/.test(name))) {
    const supabase = createServerClient(supabaseUrl, supabaseKey, {
      cookieOptions: { secure: process.env.APP_BASE_URL?.trim().startsWith("https://") },
      cookies: {
        getAll: () => request.cookies.getAll(),
        setAll(cookies, headers) {
          cookies.forEach(({ name, value }) => request.cookies.set(name, value));
          response = NextResponse.next({ request });
          cookies.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
          Object.entries(headers).forEach(([name, value]) => response.headers.set(name, value));
        },
      },
    });
    // Use the same authoritative session check as the protected layouts and APIs.
    const { data, error } = await supabase.auth.getUser();
    if (!error && data.user) {
      response.headers.set("Cache-Control", "private, no-store");
      return response;
    }
  }
  const redirect = NextResponse.redirect(new URL(loginDestination(next), request.url));
  response.cookies.getAll().forEach((cookie) => redirect.cookies.set(cookie));
  for (const header of ["Expires", "Pragma"]) {
    const value = response.headers.get(header);
    if (value) redirect.headers.set(header, value);
  }
  redirect.headers.set("Cache-Control", "private, no-store");
  return redirect;
}

export const config = {
  matcher: [
    "/dashboard/:path*", "/alumni/:path*", "/alumni-dashboard/:path*",
    "/mentorship/:path*", "/messages/:path*", "/career-assistant/:path*",
    "/career-roadmap/:path*", "/resume-review/:path*", "/settings/:path*", "/profile/:path*",
  ],
};
