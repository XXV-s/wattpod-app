import { admin, json, podRequest } from "../_shared/http.ts";
import { checkReading } from "../_shared/validate.ts";

Deno.serve(async (req) => {
  const r = await podRequest(req);
  if (r instanceof Response) return r;
  const problem = checkReading(r.body);
  if (problem) return json({ error: problem }, 400);

  const { data, error } = await admin.rpc("ingest_reading", { p_key_hash: r.keyHash, r: r.body });
  if (error) {
    console.error("ingest_reading", error.code, error.message);
    return json({ error: "could not store the reading" }, 500);
  }
  return data ? json(data) : json({ error: "unknown device or wrong key" }, 401);
});
