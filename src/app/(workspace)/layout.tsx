import { Suspense, type ReactNode } from "react";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { WorkspaceSession } from "@/components/auth/WorkspaceSession";

async function VerifiedWorkspace({ children }: { children: ReactNode }) {
  if (!isSupabaseConfigured()) redirect("/login");
  const client = await createClient();
  const { data: { user } } = await client.auth.getUser();
  if (!user) redirect("/login");
  return <WorkspaceSession userId={user.id}>{children}</WorkspaceSession>;
}

export default function Layout({ children }: { children: ReactNode }) {
  return <Suspense fallback={<p className="p-8 text-sm">Loading workspace…</p>}>
    <VerifiedWorkspace>{children}</VerifiedWorkspace>
  </Suspense>;
}
