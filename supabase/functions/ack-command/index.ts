import { admin, json, podRequest } from "../_shared/http.ts";
import { checkAck } from "../_shared/validate.ts";

Deno.serve(async (req) => {
  const r = await podRequest(req);
  if (r instanceof Response) return r;
  const problem = checkAck(r.body);
  if (problem) return json({ error: problem }, 400);

  const b = r.body as { device_code: string; command_id: string; status: string; load_w?: number };
  const { data, error } = await admin.rpc("ack_command", {
    p_key_hash: r.keyHash,
    p_device_code: b.device_code,
    p_command_id: b.command_id,
    p_status: b.status,
    p_load_w: b.load_w ?? null,
  });
  if (error) {
    console.error("ack_command", error.code, error.message);
    return json({ error: "could not store the acknowledgement" }, 500);
  }
  if (!data) return json({ error: "unknown device or wrong key" }, 401);
  return data.ok ? json(data) : json({ error: "unknown command" }, 404);
});
