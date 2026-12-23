// Writes the running local stack's address and public key to app/local.env.json (git-ignored) for flutter build/run.
import { writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { stack } from "./local.mjs";
const s = stack();
if (!s.url || !s.publishable) throw new Error("The local backend is not running. Start it with: npx supabase start");
const file = fileURLToPath(new URL("../app/local.env.json", import.meta.url));
writeFileSync(file, JSON.stringify({ SUPABASE_URL: s.url, SUPABASE_KEY: s.publishable }, null, 2));
console.log("Wrote", file);
