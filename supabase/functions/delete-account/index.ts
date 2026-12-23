import { admin, cors, json, signedIn } from "../_shared/http.ts";

// PDPA erasure: removing the login cascades to every table.
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "DELETE") return json({ error: "use DELETE" }, 405, cors);
  const who = await signedIn(req);
  if (!who) return json({ error: "not signed in" }, 401, cors);
  const { error } = await admin.auth.admin.deleteUser(who.user.id);
  if (error) {
    console.error("deleteUser", error.message);
    return json({ error: "could not delete the account" }, 500, cors);
  }
  return json({ deleted: true }, 200, cors);
});
