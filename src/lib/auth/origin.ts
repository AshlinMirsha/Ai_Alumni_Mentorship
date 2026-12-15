const loopbackHosts = ["localhost", "127.0.0.1"];

export function appOrigin(request: Request): string | null {
  const development = process.env.NODE_ENV === "development";
  const baseUrl = process.env.APP_BASE_URL?.trim() || (development ? "http://localhost:3000" : "");
  let url: URL;
  try {
    url = new URL(baseUrl);
  } catch {
    return null;
  }

  const loopback = url.protocol === "http:" && loopbackHosts.includes(url.hostname);
  if ((!loopback && url.protocol !== "https:") || url.username || url.password ||
      url.pathname !== "/" || url.search || url.hash || url.hostname.includes("*")) {
    return null;
  }

  if (development && loopback) {
    // Next.js can normalize loopback URLs to localhost. Auth cookies use the browser's host.
    const host = request.headers.get("host");
    const port = url.port ? `:${url.port}` : "";
    if (host === `localhost${port}` || host === `127.0.0.1${port}`) {
      return `${url.protocol}//${host}`;
    }
  }
  return url.origin;
}

export function sameOrigin(request: Request): boolean {
  return mutationOrigin(request) !== null;
}

export function mutationOrigin(request: Request): string | null {
  const expected = appOrigin(request);
  const site = request.headers.get("sec-fetch-site");
  return expected && request.headers.get("origin") === expected &&
    (site === null || site === "same-origin") ? expected : null;
}
