import { admin, signedIn } from "../_shared/http.ts";
import { cors, json } from "../_shared/json.ts";

// PDPA erasure: the login, everything that hangs off it, and its sign-in history, in one transaction.
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "DELETE") return json({ error: "use DELETE" }, 405, cors);
  const who = await signedIn(req);
  if (!who) return json({ error: "not signed in" }, 401, cors);
  const { error } = await admin.rpc("erase_account", { p_user: who.user.id });
  if (error) {
    console.error("erase_account", error.message);
    return json({ error: "could not delete the account" }, 500, cors);
  }
  return json({ deleted: true }, 200, cors);
});
