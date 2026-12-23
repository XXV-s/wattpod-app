// The running pod functions against the PRD section 5 contract.
import { asAdmin, newHousehold, stack } from "../local.mjs";

const h = await newHousehold("contract");
const sample = {
  device_code: h.code, ts_ms: 184200, b1_w: 1490.2, b2_w: 380.5, b3_w: 210.0, main_w: 2140.0, voltage_v: 238.4, kwh: 14.8231,
  present: true, state: "IDLE", relay_on: true, faults: { b1: false, b2: false, b3: false, main: false },
  nilm: { ac_w: 1490.0, water_heater_w: 0.0, kitchen_w: 380.0, lighting_w: 210.0, residual_w: 60.0 },
};
const send = async (fn, body, key = h.deviceKey) => (await fetch(`${stack().url}/functions/v1/${fn}`, {
  method: "POST", headers: { "Content-Type": "application/json", ...(key ? { "x-device-key": key } : {}) }, body: JSON.stringify(body),
})).status;
const rows = async () => (await asAdmin(`/rest/v1/telemetry_1s?select=main_w,nilm_ac_w,residual_w&device_id=eq.${h.deviceId}`)).data;
const without = (k) => { const { [k]: _, ...rest } = sample; return rest; };

let bad = 0;
const expect = async (what, want, got) => { const g = await got; if (g !== want) bad++; console.log(g === want ? "ok  " : "FAIL", what, g === want ? "" : `(wanted ${want}, got ${g})`); };

await expect("the PRD sample payload is accepted", 200, send("ingest-telemetry", sample));
await expect("and stored once", 1, rows().then((r) => r.length));
await expect("with its values intact", "2140/1490/60", rows().then(([r]) => `${r.main_w}/${r.nilm_ac_w}/${r.residual_w}`));
await Promise.all([
  expect("a wrong key is refused", 401, send("ingest-telemetry", sample, "wrong")),
  expect("a missing key is refused", 401, send("ingest-telemetry", sample, null)),
  expect("another pod's code is refused", 401, send("ingest-telemetry", { ...sample, device_code: "WATTPOD-OTHER" })),
  expect("an unknown field is refused", 400, send("ingest-telemetry", { ...sample, note: "x" })),
  expect("a waveform array is refused", 400, send("ingest-telemetry", { ...sample, waveform: [0.1, 0.2, 0.3] })),
  expect("a waveform hidden inside nilm is refused", 400, send("ingest-telemetry", { ...sample, nilm: { ...sample.nilm, samples: [1, 2] } })),
  expect("an array in place of a number is refused", 400, send("ingest-telemetry", { ...sample, main_w: [2140, 2141] })),
  expect("a missing field is refused", 400, send("ingest-telemetry", without("main_w"))),
  expect("an unknown command cannot be acknowledged", 404, send("ack-command", { device_code: h.code, command_id: "00000000-0000-4000-8000-000000000000", status: "ACKED" })),
  expect("a wrong key cannot acknowledge", 401, send("ack-command", { device_code: h.code, command_id: "00000000-0000-4000-8000-000000000000", status: "ACKED" }, "wrong")),
]);
await expect("nothing refused was stored", 1, rows().then((r) => r.length));
await expect("per-circuit fallback (no nilm) is accepted", 200, send("ingest-telemetry", without("nilm")));
await expect("the optional Branch 2 relay state is accepted", 200, send("ingest-telemetry", { ...sample, relay_b2_on: true }));
console.log(bad ? `CONTRACT CHECKS FAILED: ${bad}` : "ALL CONTRACT CHECKS PASSED");
process.exit(bad ? 1 : 0);
