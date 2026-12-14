import { createClient } from "@supabase/supabase-js";
import { supabaseUrl } from "./config";

export function isServiceRoleConfigured() {
  return Boolean(supabaseUrl && process.env.SUPABASE_SERVICE_ROLE_KEY?.trim());
}

export function getAdminClient() {
  if (!isServiceRoleConfigured()) throw new Error("Supabase service role is required for this operation.");
  return createClient(supabaseUrl, process.env.SUPABASE_SERVICE_ROLE_KEY!.trim(), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}
