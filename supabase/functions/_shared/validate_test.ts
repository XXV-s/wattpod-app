import { checkAck, checkReading } from "./validate.ts";

const sample = () => ({
  device_code: "WATTPOD-G10-001", ts_ms: 184200, b1_w: 1490.2, b2_w: 380.5, b3_w: 210.0, main_w: 2140.0,
  voltage_v: 238.4, kwh: 14.8231, present: true, state: "IDLE", relay_on: true,
  faults: { b1: false, b2: false, b3: false, main: false },
  nilm: { ac_w: 1490.0, water_heater_w: 0.0, kitchen_w: 380.0, lighting_w: 210.0, residual_w: 60.0 },
});
const eq = (a: unknown, b: unknown) => { if (a !== b) throw new Error(`expected ${b}, got ${a}`); };

Deno.test("accepts the PRD sample", () => eq(checkReading(sample()), null));
Deno.test("accepts a reading without NILM", () => { const { nilm: _, ...r } = sample(); eq(checkReading(r), null); });
Deno.test("accepts a branch 2 relay state", () => eq(checkReading({ ...sample(), relay_b2_on: true }), null));
Deno.test("rejects a waveform array", () => eq(checkReading({ ...sample(), waveform: [1, 2, 3] }), "unknown field: waveform"));
Deno.test("rejects a waveform hidden in nilm", () =>
  eq(checkReading({ ...sample(), nilm: { ...sample().nilm, samples: [1] } }), "unknown field: nilm.samples"));
Deno.test("rejects an array in place of a number", () => eq(checkReading({ ...sample(), main_w: [1, 2] }), "invalid value: main_w"));
Deno.test("rejects inherited names", () => eq(checkReading(JSON.parse(JSON.stringify({ ...sample(), constructor: 1 }))), "unknown field: constructor"));
Deno.test("rejects missing, negative and unknown state", () => {
  const { b1_w: _, ...r } = sample();
  eq(checkReading(r), "missing field: b1_w");
  eq(checkReading({ ...sample(), b1_w: -1 }), "invalid value: b1_w");
  eq(checkReading({ ...sample(), state: "PARTY" }), "invalid value: state");
  eq(checkReading(null), "body must be an object");
});
Deno.test("checks acknowledgements", () => {
  const a = { device_code: "WATTPOD-G10-001", command_id: crypto.randomUUID(), status: "VERIFIED", load_w: 3 };
  eq(checkAck(a), null);
  eq(checkAck({ ...a, status: "PENDING" }), "invalid value: status");
});
