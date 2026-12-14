import { Suspense } from "react";
import { redirect } from "next/navigation";

async function MentorLink({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  return redirect("/alumni/" + encodeURIComponent(slug));
}

export default function Page(props: { params: Promise<{ slug: string }> }) {
  return <Suspense fallback={null}><MentorLink {...props} /></Suspense>;
}
