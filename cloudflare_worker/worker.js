const STATUS_URL = "https://raw.githubusercontent.com/Wang-Ao-SCU/MatNexus/main/status.json";

async function currentBackend() {
  const response = await fetch(`${STATUS_URL}?ts=${Math.floor(Date.now() / 15000)}`, {
    cf: { cacheEverything: true, cacheTtl: 15 },
  });
  if (!response.ok) {
    throw new Error(`Status lookup failed: HTTP ${response.status}`);
  }
  const status = await response.json();
  const backend = new URL(status.current_url);
  if (backend.protocol !== "https:" || !backend.hostname.endsWith(".trycloudflare.com")) {
    throw new Error("Status file contains an invalid tunnel URL");
  }
  return backend;
}

function proxyRequest(request, backend) {
  const incoming = new URL(request.url);
  const target = new URL(incoming.pathname + incoming.search, backend);
  const headers = new Headers(request.headers);
  headers.set("X-Forwarded-Host", incoming.host);
  headers.set("X-Forwarded-Proto", "https");

  if (headers.has("Origin")) {
    headers.set("Origin", backend.origin);
  }
  if (headers.has("Referer")) {
    headers.set("Referer", new URL(headers.get("Referer")).href.replace(incoming.origin, backend.origin));
  }

  const init = {
    method: request.method,
    headers,
    redirect: "manual",
  };
  if (request.method !== "GET" && request.method !== "HEAD") {
    init.body = request.body;
  }
  return new Request(target, init);
}

function serviceUnavailable(message) {
  return new Response(
    `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>MatNexus</title></head><body style="font-family:Arial,sans-serif;max-width:720px;margin:64px auto;padding:0 24px;color:#17212b"><h1>MatNexus is reconnecting</h1><p>The backend tunnel is being refreshed. Please try again in one minute.</p><p style="color:#68737d;font-size:14px">${message}</p></body></html>`,
    { status: 503, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } },
  );
}

export default {
  async fetch(request) {
    try {
      const backend = await currentBackend();
      const upstream = await fetch(proxyRequest(request, backend));

      if (upstream.webSocket) {
        return upstream;
      }

      const headers = new Headers(upstream.headers);
      const location = headers.get("Location");
      if (location) {
        headers.set("Location", location.replace(backend.origin, new URL(request.url).origin));
      }
      headers.set("Cache-Control", "no-store");
      return new Response(upstream.body, {
        status: upstream.status,
        statusText: upstream.statusText,
        headers,
      });
    } catch (error) {
      return serviceUnavailable(error instanceof Error ? error.message : "Unknown proxy error");
    }
  },
};
