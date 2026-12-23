// Runs the row-level security tests, then proves they would notice a hole: one policy is removed, and they must fail.
import { execSync, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
const cwd = fileURLToPath(new URL("../..", import.meta.url));
const test = () => { const r = spawnSync("npx supabase test db supabase/tests/security.test.sql", { cwd, shell: true, encoding: "utf8" }); return { pass: r.status === 0, out: r.stdout + r.stderr }; };
const sql = (q) => execSync("docker exec -i supabase_db_wattpod-app psql -U postgres -v ON_ERROR_STOP=1 -q", { input: q });
const DROP = "alter table public.telemetry_1s disable row level security; drop policy owner_read on public.telemetry_1s;";
const RESTORE = `drop policy if exists owner_read on public.telemetry_1s;
create policy owner_read on public.telemetry_1s for select to authenticated using ((select auth.uid()) = user_id);
alter table public.telemetry_1s enable row level security;`;

const good = test();
let broken;
sql(DROP);
try { broken = test(); } finally { sql(RESTORE); }
const after = test();
console.log(good.pass ? "ok  " : "FAIL", "user B can read and change none of user A's rows");
console.log(!broken.pass && /not ok|Failed test/i.test(broken.out) ? "ok  " : "FAIL", "the test fails when one table's policy is removed");
console.log(after.pass ? "ok  " : "FAIL", "the policy is back and the test passes again");
const all = good.pass && !broken.pass && after.pass;
if (!all) console.log(good.out, broken.out, after.out);
console.log(all ? "ISOLATION CHECK PASSED" : "ISOLATION CHECK FAILED");
process.exit(all ? 0 : 1);
