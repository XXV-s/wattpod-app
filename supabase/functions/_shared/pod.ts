// What the two pod functions share. No supabase-js here: a cold worker has to load everything it imports
// before it can answer, and a slow answer delays the switch command inside it.
import { json } from "./json.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

/** Calls one database function with full access. */
export async function rpc(name: string, args: Record<string, unknown>) {
  const res = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: key, Authorization: `Bearer ${key}` },
    body: JSON.stringify(args),
  });
  const text = await res.text();
  if (!res.ok) {
    console.error(name, res.status, text);
    return { data: null, failed: true };
  }
  return { data: text ? JSON.parse(text) : null, failed: false };
}

/** Reads a small JSON body from a pod and hashes its key. Returns a Response if either is unusable. */
export async function podRequest(req: Request): Promise<Response | { body: unknown; keyHash: string }> {
  if (req.method !== "POST") return json({ error: "use POST" }, 405);
  const key = req.headers.get("x-device-key");
  if (!key) return json({ error: "missing x-device-key" }, 401);
  const text = await req.text();
  if (text.length > 4096) return json({ error: "body too large" }, 413);
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    return json({ error: "body is not JSON" }, 400);
  }
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key));
  const keyHash = [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
  return { body, keyHash };
}
