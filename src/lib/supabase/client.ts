import { createBrowserClient } from "@supabase/ssr";
import { isSupabaseConfigured, supabaseKey, supabaseUrl } from "./config";

export { isSupabaseConfigured };

export function getSupabaseClient() {
  if (!isSupabaseConfigured()) throw new Error("Supabase URL and publishable key are required.");
  return createBrowserClient(supabaseUrl, supabaseKey, {
    cookieOptions: { secure: typeof window !== "undefined" && window.location.protocol === "https:" },
  });
}

export const createClient = getSupabaseClient;
