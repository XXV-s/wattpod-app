// Switch commands against the simulated pod, with the Today screen open throughout. A SIMULATOR result, not a hardware one.
//   node tools/checks/latency.mjs                                            10 minutes, 100 toggles
//   node tools/checks/latency.mjs --minutes 1 --toggles 10 --ack-delay 3000  must FAIL: a pod that takes 3 s
import { spawn } from "node:child_process";
import { parseArgs } from "node:util";
import { fileURLToPath } from "node:url";
import { App, PHONE, launch, sleep } from "./browser.mjs";
import { asAdmin, call, newHousehold, stack } from "../local.mjs";

const { values: o } = parseArgs({ options: { minutes: { type: "string", default: "10" }, toggles: { type: "string", default: "100" }, "ack-delay": { type: "string", default: "400" } } });
const total = Number(o.toggles), runMs = Number(o.minutes) * 60000;
const h = await newHousehold("latency");
const sim = fileURLToPath(new URL("../device_sim.mjs", import.meta.url));
const pod = spawn(process.execPath, [sim, "--url", stack().url, "--code", h.code, "--key", h.deviceKey, "--port", "8795", "--ack-delay", o["ack-delay"], "--quiet"], { stdio: "inherit" });
const env = await launch();
let failed = 1;
try {
  const a = await App.open(env, { ...PHONE, deviceScaleFactor: 1 });
  await a.type("Email", h.email); await a.type("Password", h.password); await a.page.keyboard.press("Enter");
  await a.see("I understand and consent"); await a.tap("I understand and consent"); await a.tap("Accept & Continue", { role: "button" });
  await a.see(/^Live {2}·/, 20000);

  const start = Date.now();
  let running = true, last = "", changedAt = start, longest = 0, changes = 0;
  const watching = (async () => {
    while (running) {
      const now = (await a.find(/^\d[\d.]* k?W$/))?.text;
      if (now && now !== last) { last = now; changes++; longest = Math.max(longest, Date.now() - changedAt); changedAt = Date.now(); }
      await sleep(500);
    }
    longest = Math.max(longest, Date.now() - changedAt);
  })();
  // Once a second, time the layers under the pod, so a slow spell can be traced to one of them.
  const slow = [], timed = async (what, f) => { const t = Date.now(); await f().catch(() => {}); const ms = Date.now() - t; if (ms > 700) slow.push(`${new Date(t).toISOString().slice(11, 19)} ${what} ${ms} ms`); };
  const probe = setInterval(() => {
    const due = Date.now(); setTimeout(() => { const late = Date.now() - due - 100; if (late > 700) slow.push(`${new Date(due).toISOString().slice(11, 19)} this PC ${late} ms`); }, 100);
    timed("gateway", () => fetch(stack().url + "/auth/v1/health"));
    timed("database", () => call("/rest/v1/devices?select=id&limit=1", { token: h.token }));
    timed("function start", () => fetch(stack().url + "/functions/v1/ingest-telemetry"));
  }, 1000);
  const steps = [["IR_AC_OFF", {}], ["RELAY_OFF", { branch: "b2" }], ["IR_AC_ON", {}], ["RELAY_ON", { branch: "b2" }]];
  for (let i = 0; i < total; i++) {
    const [command, payload] = steps[i % 4];
    const r = await call("/rest/v1/device_commands", { method: "POST", token: h.token, body: { device_id: h.deviceId, command, payload } });
    if (r.status !== 201) throw new Error("command refused: " + r.text);
    await sleep(Math.max(0, start + ((i + 1) * runMs) / total - Date.now()));
  }
  await sleep(5000);
  running = false; clearInterval(probe); await watching;

  const { data } = await asAdmin(`/rest/v1/device_commands?select=command,status,latency_ms,created_at&device_id=eq.${h.deviceId}`);
  const readings = (await asAdmin(`/rest/v1/telemetry_1s?select=id&device_id=eq.${h.deviceId}&limit=5000`)).data.length;
  const answered = data.filter((c) => c.status === "ACKED" || c.status === "VERIFIED");
  const ms = answered.map((c) => c.latency_ms).sort((x, y) => x - y);
  const at = (q) => ms[Math.min(ms.length - 1, Math.ceil(q * ms.length) - 1)];
  const minutes = (Date.now() - start) / 60000;
  const checks = [
    [`${answered.length} of ${total} toggles acknowledged`, data.length === total && answered.length === total],
    [`95% within ${(at(0.95) / 1000).toFixed(2)} s (median ${(at(0.5) / 1000).toFixed(2)}, slowest ${(at(1) / 1000).toFixed(2)}); limit 2.0`, at(0.95) < 2000],
    [`Today changed ${changes} times in ${minutes.toFixed(1)} min, longest still spell ${(longest / 1000).toFixed(1)} s; limit 10`, changes > minutes * 10 && longest < 10000],
    [`no app errors`, a.errors.length === 0],
  ];
  for (const [m, good] of checks) console.log(good ? "ok  " : "FAIL", m);
  console.log(`      ${readings} readings stored (some of the first minute may be before the clock started)`);
  for (const c of data.filter((c) => c.latency_ms > 1600)) console.log(`      slow: ${c.created_at.slice(11, 19)} ${c.command} ${c.latency_ms} ms`);
  for (const x of slow) console.log("      stall:", x);
  failed = checks.some(([, g]) => !g) ? 1 : 0;
  console.log(failed ? "LATENCY CHECK FAILED" : "LATENCY CHECK PASSED (simulated pod)");
} finally { pod.kill(); await env.close(); }
process.exit(failed);
