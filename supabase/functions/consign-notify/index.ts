// Consigner portal: phone notifications. Consigners hear when an item is approved, denied, QC'd, locked or paid.
// Admins hear when a consigner submits a claim (on the phones where they turned notifications on in either app).
// Deploy as an Edge Function named exactly "consign-notify" with "Verify JWT" turned OFF.
// Secrets it needs (the same ones the repack ledger's notify function uses): VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, NOTIFY_SECRET.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

type Row = { id: number; user_id: string | null; kind: string; title: string; body: string; url: string };
const plural = (n: number, w: string) => n + " " + w + (n === 1 ? "" : "s");
const VERB: Record<string, string> = { approved: "approved", denied: "not accepted", qc: "checked at QC", locked: "locked for payout" };

Deno.serve(async (req) => {
  if (req.headers.get("x-notify-secret") !== Deno.env.get("NOTIFY_SECRET")) return new Response("no", { status: 401 });
  // wait a moment so a whole claim reviewed at once goes out as one notification
  await new Promise((r) => setTimeout(r, 5000));
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data: rows, error } = await sb.from("consign_notify_q").update({ sent: true }).eq("sent", false).select();
  if (error || !rows || !rows.length) return new Response("nothing");

  // one message per person and kind
  const groups = new Map<string, Row[]>();
  for (const r of rows as Row[]) {
    const k = (r.user_id ?? "admins") + "|" + r.kind;
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k)!.push(r);
  }

  // who gets what
  const { data: admins } = await sb.from("profiles").select("id").eq("role", "admin");
  const adminIds = new Set((admins ?? []).map((a: any) => a.id));
  const { data: csubs } = await sb.from("consign_push_subs").select("*");
  const { data: msubs } = await sb.from("push_subs").select("*");

  webpush.setVapidDetails("https://milakuang.github.io/Izea-Ozone/", Deno.env.get("VAPID_PUBLIC_KEY")!, Deno.env.get("VAPID_PRIVATE_KEY")!);
  const deadC: string[] = [], deadM: string[] = [];
  let sent = 0;
  const jobs: Promise<void>[] = [];

  for (const [k, list] of groups) {
    const [who, kind] = k.split("|");
    const one = list.length === 1;
    const msg = one
      ? { title: list[0].title, body: list[0].body }
      : kind === "paid"
        ? { title: plural(list.length, "payout") + " sent", body: list.map((r) => r.title).join(", ") }
        : kind === "submitted"
          ? { title: plural(list.length, "new claim") + " to review", body: list.map((r) => r.title.replace(/ submitted a claim$/, "")).join(", ") }
          : { title: plural(list.length, "card") + " " + (VERB[kind] ?? "updated"), body: list.map((r) => r.title.replace(/^[^:]+:\s*/, "")).slice(0, 3).join(", ") + (list.length > 3 ? " +" + (list.length - 3) + " more" : "") };
    const payload = JSON.stringify({ ...msg, tag: "consign-" + kind + "-" + list[0].id, url: list[0].url || "partner/" });

    const targets: { endpoint: string; p256dh: string; auth: string; table: "c" | "m" }[] = [];
    const seen = new Set<string>();
    const add = (s: any, table: "c" | "m") => { if (!seen.has(s.endpoint)) { seen.add(s.endpoint); targets.push({ ...s, table }); } };
    if (who === "admins") {
      (msubs ?? []).forEach((s: any) => add(s, "m"));
      (csubs ?? []).filter((s: any) => adminIds.has(s.user_id)).forEach((s: any) => add(s, "c"));
    } else {
      (csubs ?? []).filter((s: any) => s.user_id === who).forEach((s: any) => add(s, "c"));
    }
    for (const t of targets) {
      jobs.push((async () => {
        try {
          await webpush.sendNotification({ endpoint: t.endpoint, keys: { p256dh: t.p256dh, auth: t.auth } }, payload, { TTL: 86400, urgency: "high" });
          sent++;
        } catch (e: any) {
          if (e && (e.statusCode === 404 || e.statusCode === 410)) (t.table === "c" ? deadC : deadM).push(t.endpoint);
        }
      })());
    }
  }
  await Promise.all(jobs);
  if (deadC.length) await sb.from("consign_push_subs").delete().in("endpoint", [...new Set(deadC)]);
  if (deadM.length) await sb.from("push_subs").delete().in("endpoint", [...new Set(deadM)]);
  await sb.from("consign_notify_q").delete().lt("created_at", new Date(Date.now() - 7 * 864e5).toISOString());
  return new Response(JSON.stringify({ events: rows.length, sent }), { headers: { "Content-Type": "application/json" } });
});
