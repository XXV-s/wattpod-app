// The app, the local backend and the simulated pod working together, end to end.
// Three independent parts, each with its own household, pod and browser. No argument runs all of them together.
import { execSync, spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { App, PHONE, launch, sleep } from "./browser.mjs";
import { asAdmin, call, newHousehold, stack } from "../local.mjs";

const PARTS = ["switches", "warnings", "data"];
const part = process.argv[2];
if (!part) {
  const codes = await Promise.all(PARTS.map((p) => new Promise((r) =>
    spawn(process.execPath, [fileURLToPath(import.meta.url), p], { stdio: "inherit" }).on("exit", r))));
  const failed = PARTS.filter((_, i) => codes[i] !== 0);
  console.log(failed.length ? "LIVE CHECKS FAILED: " + failed.join(", ") : "ALL LIVE CHECKS PASSED");
  process.exit(failed.length ? 1 : 0);
}
if (!PARTS.includes(part)) throw new Error("parts are: " + PARTS.join(", "));

const sim = fileURLToPath(new URL("../device_sim.mjs", import.meta.url));
const env = await launch();
const h = await newHousehold("live-" + part);
const port = 8790 + PARTS.indexOf(part);
const pod = spawn(process.execPath, [sim, "--url", stack().url, "--code", h.code, "--key", h.deviceKey, "--port", port, "--quiet"], { stdio: "inherit" });
const control = (p) => fetch(`http://127.0.0.1:${port}${p}`).then((r) => r.json());
const ok = (m) => console.log("ok  ", `[${part}]`, m);
const until = async (f, what, ms = 8000) => { for (const e = Date.now() + ms; Date.now() < e; await sleep(200)) if (await f()) return; throw new Error("timed out: " + what); };

/** Taps a switch once the app shows it in the other position and unlocked (it locks while a command is in flight), so a slow screen cannot turn "off" into "on". */
const flip = async (name, to) => {
  await until(async () => { const n = await a.find(name, "switch"); return n?.checked === String(!to) && n.disabled !== "true"; }, `${name} to be ready to turn ${to ? "on" : "off"}`);
  await a.tap(name, { role: "switch", dx: 0.93 });
};

let a;
try {
  await until(async () => (await asAdmin(`/rest/v1/telemetry_1s?select=id&limit=1&device_id=eq.${h.deviceId}`)).data.length, "the pod's first reading", 20000);
  a = await App.open(env, { ...PHONE, deviceScaleFactor: 1 }, { clockAheadMs: part === "warnings" ? 25000 : 0 }); // drawing at 3x starves the local functions of CPU; screenshots.mjs covers 3x
  await a.type("Email", h.email);
  await a.type("Password", h.password);
  await a.page.keyboard.press("Enter");
  await a.see("I understand and consent");
  await a.tap("Accept & Continue", { role: "button" });
  await sleep(800);
  if (!(await a.has("I understand and consent"))) throw new Error("consent was skipped without the tick");
  if (part === "switches") ok("consent blocks until the box is ticked");
  await a.tap("I understand and consent");
  await a.tap("Accept & Continue", { role: "button" });
  await a.see(/^Live {2}·/);
  if (part === "switches") {
    const seen = new Set();
    for (let i = 0; i < 6; i++) { seen.add((await a.find(/^\d[\d.]* kW$/))?.text); await sleep(1100); }
    if (seen.size < 3) throw new Error("the live figure is not changing: " + [...seen]);
    ok("live watts change every second: " + [...seen].join(", "));
    await a.shotAll("live-today");

    await a.tab("Control");
    await flip(/^Air-Conditioner/, false);
    await until(async () => !(await control("/state")).ac, "pod AC off");
    await a.see("Verified OFF < 20 W"); await a.see("Air-Conditioner turned off");
    await flip(/^Water Heater/, false);
    await until(async () => !(await control("/state")).b2, "pod B2 off");
    await a.see("Water Heater turned off");
    ok("both switches reach the pod, are verified and are logged");
    await flip(/^Air-Conditioner/, true);
    await until(async () => (await control("/state")).ac, "pod AC on");

    // Each load can fail while the other is healthy, whatever the pod says about its relay. Only the right one is blamed.
    await flip(/^Water Heater/, true);
    await until(async () => (await control("/state")).b2, "pod B2 on");
    const blamed = async () => {
      const top = (await a.find(/^Water Heater/, "switch")).y;
      return [...new Set((await a.nodes()).filter((n) => n.text === "FAULT — Safe State").map((n) => (n.y < top ? "AC" : "heater")))].join();
    };
    for (const [query, name, want] of [["load=b1", /^Air-Conditioner/, "AC"], ["load=b1&relay=off", /^Air-Conditioner/, "AC"], ["load=b2", /^Water Heater/, "heater"]]) {
      await control("/fault?" + query);
      await a.top();
      await flip(name, false);
      await a.see("FAULT — Safe State");
      await sleep(2500); // later readings must not move the blame
      await a.top();
      const got = await blamed();
      if (got !== want) throw new Error(`fault ${query}: blamed ${got || "nothing"}, not ${want}`);
      if (query === "load=b1") await a.shot("live-fault");
      await a.tap("Reset after checking"); await a.gone("FAULT — Safe State");
    }
    ok("a failed switch-off shows FAULT — Safe State on the load that failed, and only there");
  }
  if (part === "warnings") {
    await a.tab("Control");
    for (const tab of ["Today", "Breakdown", "Settings", "Control"]) {
      await a.tab(tab);
      await control("/warning");
      await a.see("Keep On (Cancel)", 5000);
      await sleep(500); // let the sheet finish sliding up before aiming at a button
      if (tab === "Today") await a.shot("live-warning");
      await a.tap("Keep On (Cancel)", { role: "button" });
      await a.gone("Keep On (Cancel)");
    }
    await until(async () => (await control("/state")).received.filter((c) => c === "CANCEL_WARNING").length === 4, "all four cancels to reach the pod");
    await a.see("Kept on — you tapped Keep On");
    ok("the warning covers every tab, Keep On reaches the pod, and it is logged");

    await a.tab("Settings"); await a.tap("Read the notice", { role: "button" }); await sleep(700);
    await control("/warning"); await a.see("Keep On (Cancel)", 5000); await sleep(500);
    await a.tap("Keep On (Cancel)", { role: "button" }); await a.gone("Keep On (Cancel)");
    await a.page.keyboard.press("Escape"); await sleep(700);
    await a.tap("Licences", { role: "button" }); await sleep(1500);
    await control("/warning"); await a.see("Keep On (Cancel)", 5000); await sleep(500);
    await a.tap("Keep On (Cancel)", { role: "button" }); await a.gone("Keep On (Cancel)");
    await a.page.goBack().catch(() => {});
    await until(() => a.find("Licences", "button"), "Settings to come back");
    ok("the warning also covers an open sheet and another page, on a device whose clock is 25 s fast");
    await a.tab("Control");

    await control("/warning?sec=3");
    await a.see("Keep On (Cancel)");
    await a.gone("Keep On (Cancel)");
    await a.see("Air-Conditioner switched off");
    ok("an ignored warning ends switched off, and is logged");

  }
  if (part === "data") {
    // Model states are written by the pod's service in real use.
    const model = { overall_f1: 0.89, f1_ac: 0.93, f1_water_heater: 0.9, f1_kitchen: 0.88, f1_lighting: 0.7, retired_at: "2026-12-01T00:00:00Z", drift_detected: true };
    await a.tab("Breakdown");
    await a.see("Self-labelling commissioning active");
    await asAdmin(`/rest/v1/devices?id=eq.${h.deviceId}`, { method: "PATCH", body: { operating_mode: "NILM_STEADY_STATE" } });
    await a.see("Disaggregated from the mains sensor alone"); // a mode change on its own must arrive too
    await asAdmin(`/rest/v1/nilm_model_status?device_id=eq.${h.deviceId}`, { method: "PATCH", body: model });
    await a.see("new appliance detected");
    await a.see(/By appliance/i);
    await a.shotAll("live-breakdown");
    ok("model state and drift arrive live");

    await a.tab("Settings");
    const dl = await a.page.createCDPSession();
    const dir = mkdtempSync(join(tmpdir(), "wattpod-export-"));
    await dl.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: dir, eventsEnabled: true, browserContextId: a.context.id });
    const names = {}, done = []; // names of the files that have finished
    dl.on("Browser.downloadWillBegin", (e) => (names[e.guid] = e.suggestedFilename));
    dl.on("Browser.downloadProgress", (e) => e.state === "completed" && done.push(names[e.guid]));
    const save = async (kind) => {
      await a.tap(`Export ${kind.toUpperCase()}`, { role: "button" });
      await until(() => done.some((f) => f.endsWith("." + kind)), kind + " download", 30000); // the first call may start the function
      return readFileSync(join(dir, done.find((f) => f.endsWith("." + kind))), "utf8");
    };
    const csv = await save("csv"), whole = JSON.parse(await save("json"));
    rmSync(dir, { recursive: true });
    if (whole.email !== h.email || whole.devices.length !== 1 || whole.devices[0].device_code !== h.code) throw new Error("the JSON export is not this person's data");
    if (!csv.includes(h.code) || !csv.includes(h.userId)) throw new Error("the CSV export is missing this person's data");
    const ids = new Set(JSON.stringify(whole).match(/"user_id":"[^"]+"/g));
    if (ids.size !== 1 || ![...ids][0].includes(h.userId)) throw new Error("the export holds someone else's rows");
    if (/api_key_hash/.test(csv + JSON.stringify(whole))) throw new Error("the export leaks the pod key hash");
    ok("both exports open and hold this person's data only: " + done.join(", "));

    pod.kill(); await sleep(500);
    await a.tap("Delete Account & All Data", { role: "button" });
    await a.tap("Delete everything", { role: "button" });
    await a.see("Open the demo", 30000); // may start the function cold
    const left = {};
    for (const t of ["profiles", "devices", "telemetry_1s", "telemetry_15m", "nilm_model_status", "automation_rules", "device_commands", "action_logs", "trial_days"]) {
      const r = await asAdmin(`/rest/v1/${t}?select=*&${t === "profiles" ? "id" : "user_id"}=eq.${h.userId}`);
      if (r.data.length !== 0) left[t] = r.data;
    }
    if (Object.keys(left).length) throw new Error("rows left: " + JSON.stringify(left).slice(0, 300));
    const traces = execSync(`docker exec -i supabase_db_wattpod-app psql -U postgres -tA`, { encoding: "utf8", input:
      `select (select count(*) from auth.audit_log_entries where payload::text like '%${h.userId}%' or payload::text like '%${h.email}%') + (select count(*) from auth.users where id = '${h.userId}');` }).trim();
    if (traces !== "0") throw new Error("the login's history is still stored: " + traces);
    const again = await call("/auth/v1/token?grant_type=password", { method: "POST", body: { email: h.email, password: h.password } });
    if (again.status === 200) throw new Error("the login still works");
    ok("deleting the account leaves no rows, no login and no sign-in history");
  }
  // Logging out a login that was just deleted is refused by the server, and the library ignores that by design.
  if (part === "data") a.errors = a.errors.filter((e) => !/403 .*\/auth\/v1\/logout\?scope=local$/.test(e));
  if (a.errors.length) throw new Error("the app threw errors: " + a.errors.join("\n"));
} catch (e) {
  console.log("FAILED", `[${part}]`, e.message);
  await a?.shot(`live-failure-${part}`);
  process.exitCode = 1;
} finally {
  pod.kill();
  await env.close();
}
