// Pretends to be the ESP32-S3 pod. Speaks the real ingest-telemetry and ack-command contracts.
// SIMULATED DATA: never present its numbers as bench measurements.
//
//   node tools/device_sim.mjs                      uses .device.json and the local stack
//   node tools/device_sim.mjs --warn-after 10      starts a vacancy warning after 10 s
//   node tools/device_sim.mjs --ack-delay 3000     slow pod, for proving the latency check can fail
//   node tools/device_sim.mjs --no-nilm --b2-relay=false
// While running: POST http://127.0.0.1:8787/warning | /fault?load=b1&relay=off (or on=false) | /present?on=false ; GET /state
import http from "node:http";
import { parseArgs } from "node:util";
import { loadDevice, stack } from "./local.mjs";

const { values: a } = parseArgs({ options: {
  url: { type: "string" }, code: { type: "string" }, key: { type: "string" },
  "warn-after": { type: "string" }, "ack-delay": { type: "string", default: "400" },
  "no-nilm": { type: "boolean", default: false }, "b2-relay": { type: "string", default: "true" },
  port: { type: "string", default: "8787" }, kwh: { type: "string", default: "14.8" }, quiet: { type: "boolean", default: false },
} });
const saved = a.code && a.key ? { code: a.code, deviceKey: a.key } : loadDevice();
const base = (a.url ?? stack().url) + "/functions/v1/";

const pod = {
  state: "IDLE", present: true, ac: true, b2: true, fault: null, relayOff: false, warnLeft: 0, grace: 60,
  kwh: Number(a.kwh), started: Date.now(), last: Date.now(), done: new Map(), received: [],
};
const jitter = (w, f = 0.015) => Math.max(0, w * (1 + (Math.random() * 2 - 1) * f));
const r1 = (n) => Math.round(n * 10) / 10;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const say = (...m) => a.quiet || console.log(new Date().toISOString().slice(11, 19), ...m);

async function post(path, body) {
  const res = await fetch(base + path, {
    method: "POST", headers: { "Content-Type": "application/json", "x-device-key": saved.deviceKey }, body: JSON.stringify(body),
  });
  if (!res.ok) throw new Error(`${path} ${res.status} ${await res.text()}`);
  return res.json();
}

function warn(sec = pod.grace) { pod.state = "WARNING"; pod.present = false; pod.warnLeft = sec; say("WARNING", sec, "s"); }
function acOff() { if (pod.fault === "b1") { pod.state = "FAULT_SAFE_STATE"; return false; } pod.ac = false; return true; }

function reading() {
  const now = Date.now(), t = now / 1000;
  const ac = pod.ac ? jitter(1490) : jitter(2), wh = pod.b2 && t % 300 < 90 ? jitter(1150) : 0;
  const kitchen = pod.b2 ? jitter(380) : 0, lighting = jitter(210), other = jitter(60, 0.2);
  const main = ac + wh + kitchen + lighting + other;
  pod.kwh += (main / 1000) * ((now - pod.last) / 3.6e6);
  pod.last = now;
  return {
    device_code: saved.code, ts_ms: now - pod.started, b1_w: r1(ac), b2_w: r1(wh + kitchen), b3_w: r1(lighting), main_w: r1(main),
    voltage_v: r1(jitter(239, 0.005)), kwh: Math.round(pod.kwh * 1e6) / 1e6, present: pod.present, state: pod.state, relay_on: pod.ac && !(pod.relayOff && pod.state === "FAULT_SAFE_STATE"),
    faults: { b1: false, b2: false, b3: false, main: false },
    ...(a["b2-relay"] === "true" ? { relay_b2_on: pod.b2 } : {}),
    ...(a["no-nilm"] ? {} : { nilm: { ac_w: r1(ac), water_heater_w: r1(wh), kitchen_w: r1(kitchen), lighting_w: r1(lighting), residual_w: r1(other) } }),
  };
}

async function run(c) {
  if (pod.done.has(c.id)) return;             // the server repeats a command until it is acknowledged
  pod.done.set(c.id, "running");
  pod.received.push(c.command);
  let status = "ACKED", load_w;
  const b2 = c.payload?.branch === "b2";
  if (c.command === "CANCEL_WARNING") { if (pod.state === "WARNING") { pod.state = "IDLE"; pod.warnLeft = 0; } pod.present = true; }
  else if (c.command === "RESET_RELAY") { pod.state = "IDLE"; pod.fault = null; }
  else if (/_OFF$/.test(c.command)) {
    if (!b2) acOff(); else if (pod.fault === "b2") pod.state = "FAULT_SAFE_STATE"; else pod.b2 = false;
    load_w = b2 ? (pod.b2 ? 380 : 0) : pod.ac ? 1488 : 2;
    status = load_w < 20 ? "VERIFIED" : "FAILED";
  } else if (/_ON$/.test(c.command)) { if (b2) pod.b2 = true; else { pod.ac = true; if (pod.state === "SWITCHED_OFF") pod.state = "IDLE"; } }
  await sleep(Number(a["ack-delay"]));        // time the real pod spends checking the load dropped
  const res = await post("ack-command", { device_code: saved.code, command_id: c.id, status, ...(load_w === undefined ? {} : { load_w }) });
  say(c.command, JSON.stringify(c.payload), status, res.latency_ms + " ms");
}

http.createServer((q, s) => {
  const u = new URL(q.url, "http://x");
  const on = u.searchParams.get("on") !== "false";
  if (u.pathname === "/warning") warn(Number(u.searchParams.get("sec") ?? pod.grace));
  else if (u.pathname === "/fault") { // relay=off: the pod reports the relay as off although the load still draws power
    pod.fault = on ? u.searchParams.get("load") ?? "b1" : null; pod.relayOff = u.searchParams.get("relay") === "off"; if (!on) pod.state = "IDLE";
  }
  else if (u.pathname === "/present") pod.present = on;
  s.setHeader("Content-Type", "application/json");
  const { done: _, ...view } = pod;
  s.end(JSON.stringify(view));
}).listen(Number(a.port), "127.0.0.1");

say("Simulated pod", saved.code, "posting to", base);
if (a["warn-after"]) setTimeout(() => warn(), Number(a["warn-after"]) * 1000);
setInterval(() => {
  if (pod.state === "WARNING" && --pod.warnLeft <= 0) { if (acOff()) pod.state = "SWITCHED_OFF"; say(pod.state); }
  post("ingest-telemetry", reading())
    .then((r) => { pod.grace = r.rules.warning_grace_sec; r.commands.forEach((c) => run(c).catch((e) => { pod.done.delete(c.id); say("ack failed:", e.message); })); })
    .catch((e) => console.error(saved.code, "upload failed:", e.message)); // shown even with --quiet
}, 1000);
