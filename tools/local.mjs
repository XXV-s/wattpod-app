// Shared helpers for the local tools. Reads addresses and keys from the running local stack,
// so no key is ever written into the code.
import { execSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
let cached;
export function stack() {
  if (cached) return cached;
  const out = execSync("npx supabase status -o env", { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  const env = Object.fromEntries([...out.matchAll(/^([A-Z0-9_]+)="?([^"\r\n]*)"?/gm)].map((m) => [m[1], m[2]]));
  return (cached = { url: env.API_URL, anon: env.ANON_KEY, service: env.SERVICE_ROLE_KEY, publishable: env.PUBLISHABLE_KEY });
}

export async function call(path, { method = "GET", token, key, body, headers = {} } = {}) {
  const s = stack();
  const res = await fetch(s.url + path, {
    method,
    headers: {
      apikey: key ?? s.anon,
      Authorization: `Bearer ${token ?? s.anon}`,
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
      ...headers,
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let data = text;
  try { data = JSON.parse(text); } catch { /* not JSON */ }
  return { status: res.status, data, text, headers: res.headers };
}
export const asAdmin = (path, o = {}) => call(path, { ...o, key: stack().service, token: stack().service });

/** Creates a local test login with one paired pod. */
export async function newHousehold(label = "test") {
  const id = randomBytes(4).toString("hex");
  const email = `${label}-${id}@wattpod.test`;
  const password = randomBytes(12).toString("base64url");
  const up = await call("/auth/v1/signup", { method: "POST", body: { email, password } });
  if (!up.data.access_token) throw new Error("sign-up failed: " + up.text);
  const token = up.data.access_token;
  const code = `WATTPOD-${id.toUpperCase()}`;
  const reg = await call("/rest/v1/rpc/register_device", { method: "POST", token, body: { p_device_code: code } });
  if (reg.status !== 200) throw new Error("pairing failed: " + reg.text);
  return { email, password, token, userId: up.data.user.id, deviceId: reg.data[0].device_id, deviceKey: reg.data[0].device_key, code };
}

const file = root + ".device.json";
export const saveDevice = (d) => writeFileSync(file, JSON.stringify(d, null, 2));
export const loadDevice = () => JSON.parse(readFileSync(file, "utf8"));
