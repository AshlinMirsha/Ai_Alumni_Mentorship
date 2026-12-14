import type { User } from "@supabase/supabase-js";
import { cookies } from "next/headers";
import { createServerClient } from "@supabase/ssr";
import { createClient } from "../supabase/server";
import { isSupabaseConfigured, supabaseKey, supabaseUrl } from "../supabase/config";
import { sameOrigin } from "./origin";
import type { Profile, RoleType } from "../supabase/types";

export function getClientIp(req: Request) {
  return req.headers.get("x-forwarded-for")?.split(",")[0].trim() ||
    req.headers.get("x-real-ip") || "127.0.0.1";
}

export function getBearerToken(req: Request) {
  return req.headers.get("authorization")?.match(/^Bearer\s+(\S+)$/i)?.[1] ?? null;
}

export async function getAuthenticatedUser(req: Request): Promise<{
  user: User | null;
  profile: Profile | null;
  error: string | null;
}> {
  if (!["GET", "HEAD"].includes(req.method) && !sameOrigin(req)) {
    return { user: null, profile: null, error: "Invalid origin." };
  }
  if (!isSupabaseConfigured()) return { user: null, profile: null, error: "Authentication is unavailable." };
  const token = getBearerToken(req);
  // Legacy callers can provide a Supabase bearer token. Query RLS with that same identity.
  const client = token
    ? createServerClient(supabaseUrl, supabaseKey, {
        global: { headers: { Authorization: "Bearer " + token } },
        cookies: { getAll: () => [], setAll: () => {} },
      })
    : await createClient();
  if (!token && !(await cookies()).getAll().some(({ name }) => /^sb-.+-auth-token(?:\.\d+)?$/.test(name))) {
    return { user: null, profile: null, error: "Authentication required." };
  }
  const { data: { user }, error } = await client.auth.getUser(token ?? undefined);
  if (error || !user) return { user: null, profile: null, error: "Invalid or expired session." };

  const { data: profile } = await client.from("profiles").select("*, company:companies(*)")
    .eq("id", user.id).maybeSingle();
  return { user, profile: profile as Profile | null, error: null };
}

export async function requireRole(req: Request, allowedRoles: RoleType[]) {
  const { user, profile, error } = await getAuthenticatedUser(req);
  if (!user || !profile) return { authorized: false, status: 401, error: error || "Profile unavailable." } as const;
  if (!allowedRoles.includes(profile.role) ||
      (profile.role === "alumni" && profile.verification_status !== "verified")) {
    return { authorized: false, status: 403, error: "Your account does not have permission for this operation." } as const;
  }
  return { authorized: true, status: 200, user, profile } as const;
}
