import { createServerClient } from "@supabase/ssr";
import { io } from "next/cache";
import { cookies } from "next/headers";
import { isSupabaseConfigured, supabaseKey, supabaseUrl } from "./config";

export async function createClient() {
  await io();
  if (!isSupabaseConfigured()) throw new Error("Supabase URL and publishable key are required.");
  const cookieStore = await cookies();
  return createServerClient(supabaseUrl, supabaseKey, {
    cookieOptions: { secure: process.env.APP_BASE_URL?.trim().startsWith("https://") },
    cookies: {
      getAll: () => cookieStore.getAll(),
      setAll(cookiesToSet) {
        try {
          cookiesToSet.forEach(({ name, value, options }) => cookieStore.set(name, value, options));
        } catch {
          // Proxy refreshes cookies on requests that render Server Components.
        }
      },
    },
  });
}
