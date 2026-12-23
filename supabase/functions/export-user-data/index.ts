import { signedIn } from "../_shared/http.ts";
import { cors, json } from "../_shared/json.ts";
import { toCsv } from "../_shared/csv.ts";

const PAGE = 1000;
const SETS: Record<string, [columns: string, order: string]> = {
  profiles: ["*", "id"],
  devices: ["id,device_code,name,firmware_version,operating_mode,branch_labels,last_seen_at,created_at", "id"],
  automation_rules: ["*", "id"],
  nilm_model_status: ["*", "id"],
  trial_days: ["*", "id"],
  action_logs: ["*", "id"],
  device_commands: ["*", "id"],
  telemetry_15m: ["*", "id"],
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "GET") return json({ error: "use GET" }, 405, cors);
  const who = await signedIn(req);
  if (!who) return json({ error: "not signed in" }, 401, cors);
  const format = new URL(req.url).searchParams.get("format") ?? "json";
  if (format !== "json" && format !== "csv") return json({ error: "format must be csv or json" }, 400, cors);

  const sets: Record<string, Record<string, unknown>[]> = {};
  for (const [table, [columns, order]] of Object.entries(SETS)) {
    sets[table] = [];
    for (let from = 0;; from += PAGE) {
      const { data, error } = await who.db.from(table).select(columns).order(order).range(from, from + PAGE - 1);
      if (error) {
        console.error("export", table, error.message);
        return json({ error: "could not read your data" }, 500, cors);
      }
      sets[table].push(...(data as unknown as Record<string, unknown>[]));
      if (data.length < PAGE) break;
    }
  }

  const name = `wattpod-export-${new Date().toISOString().slice(0, 10)}.${format}`;
  const headers = { ...cors, "Content-Disposition": `attachment; filename="${name}"` };
  if (format === "csv") {
    return new Response(toCsv(sets), { headers: { ...headers, "Content-Type": "text/csv; charset=utf-8" } });
  }
  return json({
    exported_at: new Date().toISOString(),
    email: who.user.email,
    note: "One-second readings are kept for 7 days only and are summarised in telemetry_15m.",
    ...sets,
  }, 200, headers);
});
