// Strict whitelist for pod messages. Anything not listed here is refused, which is what stops
// a raw waveform or radar array from ever being stored (NFR-5).

type Check = (v: unknown) => boolean;

const num = (min: number, max: number): Check => (v) =>
  typeof v === "number" && Number.isFinite(v) && v >= min && v <= max;
const bool: Check = (v) => typeof v === "boolean";
const watts = num(0, 60000);
export const isDeviceCode: Check = (v) => typeof v === "string" && /^[A-Z0-9-]{4,40}$/.test(v);

function object(required: Record<string, Check>, optional: Record<string, Check> = {}) {
  return (v: unknown, path = ""): string | null => {
    if (typeof v !== "object" || v === null || Array.isArray(v)) return `${path || "body"} must be an object`;
    const o = v as Record<string, unknown>;
    for (const k of Object.keys(o)) {
      if (!Object.hasOwn(required, k) && !Object.hasOwn(optional, k)) return `unknown field: ${path}${k}`;
    }
    for (const [k, check] of Object.entries(required)) {
      if (!Object.hasOwn(o, k)) return `missing field: ${path}${k}`;
      if (!check(o[k])) return `invalid value: ${path}${k}`;
    }
    for (const [k, check] of Object.entries(optional)) {
      if (Object.hasOwn(o, k) && !check(o[k])) return `invalid value: ${path}${k}`;
    }
    return null;
  };
}

const faults = object({ b1: bool, b2: bool, b3: bool, main: bool });
const nilm = object({ ac_w: watts, water_heater_w: watts, kitchen_w: watts, lighting_w: watts, residual_w: watts });
const reading = object({
  device_code: isDeviceCode,
  ts_ms: num(0, Number.MAX_SAFE_INTEGER),
  b1_w: watts,
  b2_w: watts,
  b3_w: watts,
  main_w: watts,
  voltage_v: num(0, 500),
  kwh: num(0, 1e7),
  present: bool,
  state: (v) => ["IDLE", "WARNING", "SWITCHED_OFF", "FAULT_SAFE_STATE"].includes(v as string),
  relay_on: bool,
  faults: () => true, // checked below so the error names the exact field
}, { nilm: () => true, relay_b2_on: bool });

/** Returns null when valid, otherwise a short reason. `nilm` may be absent (Gate 2 fallback). */
export function checkReading(v: unknown): string | null {
  const o = v as Record<string, unknown>;
  return reading(v) ?? faults(o.faults, "faults.") ?? (o.nilm === undefined ? null : nilm(o.nilm, "nilm."));
}

const UUID = /^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
export const checkAck = object({
  device_code: isDeviceCode,
  command_id: (v) => typeof v === "string" && UUID.test(v),
  status: (v) => ["ACKED", "VERIFIED", "FAILED"].includes(v as string),
}, { load_w: watts });
