const protectedPaths = new Set([
  "/dashboard", "/alumni", "/alumni-dashboard", "/mentorship", "/messages",
  "/career-assistant", "/career-roadmap", "/resume-review", "/settings", "/profile",
]);

export function safeDestination(value: unknown): string | null {
  if (typeof value !== "string" || value.length > 2048 || !value.startsWith("/") ||
      value.startsWith("//") || /[\\\x00-\x20\x7f]/.test(value)) return null;
  const url = new URL(value, "https://internal.invalid");
  if (url.origin !== "https://internal.invalid") return null;
  const pathname = url.pathname.replace(/\/$/, "");
  if (!protectedPaths.has(pathname) && !/^\/(?:alumni\/[\w-]+|alumni-dashboard(?:\/[\w-]+)+)$/.test(pathname)) return null;
  return pathname + url.search;
}

export function loginDestination(next: string): string {
  return "/login?" + new URLSearchParams({ next });
}
