import { createClient } from "npm:@supabase/supabase-js@2";

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, DELETE, OPTIONS",
};

export const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", ...headers } });

const url = Deno.env.get("SUPABASE_URL")!;
const options = { auth: { persistSession: false, autoRefreshToken: false } };

/** Full access. Only for the pod functions and account deletion. */
export const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, options);

/** Acts as the signed-in person, so row-level security applies. Null if the token is not valid. */
export async function signedIn(req: Request) {
  const token = req.headers.get("Authorization")?.replace(/^Bearer /i, "");
  if (!token) return null;
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data.user) return null;
  const db = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    ...options,
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  return { user: data.user, db };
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
