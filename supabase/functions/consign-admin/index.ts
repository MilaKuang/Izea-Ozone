// Consigner portal: admins create and manage consigner logins (sign-up stays off for everyone else).
// Deploy as an Edge Function named exactly "consign-admin". Leave "Verify JWT" ON: only signed-in admins can use it.
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const PAYOUTS = ["venmo", "zelle", "cashapp", "paypal", "cash", "other"];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const caller = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: admin } = await caller.rpc("c_is_admin");
    if (admin !== true) return reply({ error: "Only admins can manage consigners." }, 403);
    const { data: who } = await caller.rpc("c_my_name");

    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
    const b = await req.json().catch(() => ({}));
    const pw = String(b.password ?? "");

    if (b.action === "create") {
      const email = String(b.email ?? "").trim().toLowerCase();
      const name = String(b.display_name ?? "").trim();
      if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return reply({ error: "Enter a valid email." });
      if (!name) return reply({ error: "Enter a name." });
      if (pw.length < 8) return reply({ error: "The temporary password needs 8 or more characters." });
      const { data: m } = await sb.from("members").select("email").eq("email", email).maybeSingle();
      if (m) return reply({ error: "That email is a Repack Ledger admin. Use a different email for a consigner." });
      const { data: made, error } = await sb.auth.admin.createUser({ email, password: pw, email_confirm: true, user_metadata: { name } });
      if (error || !made?.user) {
        return reply({ error: /already|registered|exists/i.test(error?.message ?? "") ? "That email already has a login." : "Could not create the login: " + (error?.message ?? "unknown") });
      }
      const type = PAYOUTS.includes(b.payout_type) ? b.payout_type : null;
      const { error: pe } = await sb.from("profiles").insert({
        id: made.user.id, email, role: "consigner", display_name: name, payout_type: type,
        payout_handle: String(b.payout_handle ?? "").trim(), phone: String(b.phone ?? "").trim(), created_by: who ?? "Admin",
      });
      if (pe) {
        await sb.auth.admin.deleteUser(made.user.id);
        return reply({ error: "Could not save the profile: " + pe.message });
      }
      return reply({ ok: true, id: made.user.id });
    }

    const id = String(b.user_id ?? "");
    const { data: prof } = await sb.from("profiles").select("id, role").eq("id", id).maybeSingle();
    if (!prof || prof.role !== "consigner") return reply({ error: "Consigner not found." });

    if (b.action === "set_password") {
      if (pw.length < 8) return reply({ error: "The password needs 8 or more characters." });
      const { error } = await sb.auth.admin.updateUserById(id, { password: pw });
      return reply(error ? { error: error.message } : { ok: true });
    }

    if (b.action === "set_active") {
      const on = b.active === true;
      const { error } = await sb.auth.admin.updateUserById(id, { ban_duration: on ? "none" : "876000h" });
      if (error) return reply({ error: error.message });
      await sb.from("profiles").update({ active: on }).eq("id", id);
      return reply({ ok: true });
    }

    return reply({ error: "Unknown action" });
  } catch (e) {
    return reply({ error: "Failed: " + String((e as Error)?.message ?? e) });
  }
});
