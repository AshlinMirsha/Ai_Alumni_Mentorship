const rawUrl = process.env.NEXT_PUBLIC_SUPABASE_URL?.trim();
export const supabaseUrl = rawUrl?.replace(/\/rest\/v1\/?$|\/+$/g, "") || "";
export const supabaseKey = (process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ||
  process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY || "").trim();

export function isSupabaseConfigured(): boolean {
  try {
    const url = new URL(supabaseUrl);
    const localHttp = url.protocol === "http:" && ["localhost", "127.0.0.1"].includes(url.hostname);
    return (url.protocol === "https:" || localHttp) &&
      !url.username && !url.password && !url.search && !url.hash &&
      !url.hostname.includes("your-supabase-project") &&
      supabaseKey.length > 20 && !supabaseKey.startsWith("your-");
  } catch {
    return false;
  }
}
