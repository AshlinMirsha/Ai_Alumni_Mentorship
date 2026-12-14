export function appOrigin(request: Request): string {
  return new URL(process.env.APP_BASE_URL || request.url).origin;
}

export function sameOrigin(request: Request): boolean {
  const origin = request.headers.get("origin");
  return origin ? origin === appOrigin(request) : request.headers.get("sec-fetch-site") !== "cross-site";
}
