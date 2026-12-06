// Repack Ledger: sends phone notifications for new buys and sales.
// Deploy as an Edge Function named exactly "notify" with "Verify JWT" turned OFF.
// Secrets it needs: VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, NOTIFY_SECRET.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const money = (n: number) => "$" + (Math.round((+n || 0) * 100) / 100).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const plural = (n: number, w: string) => n + " " + w + (n === 1 ? "" : "s");

Deno.serve(async (req) => {
  if (req.headers.get("x-notify-secret") !== Deno.env.get("NOTIFY_SECRET")) return new Response("no", { status: 401 });
  // wait a moment so a lot sold together goes out as one notification
  await new Promise((r) => setTimeout(r, 5000));
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: rows, error } = await sb.from("notify_q").update({ sent: true }).eq("sent", false).select();
  if (error || !rows || !rows.length) return new Response("nothing");

  // one message per person and kind
  const groups = new Map<string, any[]>();
  for (const r of rows) {
    const kind = r.kind === "buy" ? "buy" : "sale";
    const k = kind + "|" + (r.actor || "");
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k)!.push(r);
  }
  const msgs: { actor: string; title: string; body: string; tag: string }[] = [];
  for (const [k, list] of groups) {
    const [kind, actor] = k.split("|");
    const total = list.reduce((a, r) => a + (+r.amount || 0), 0);
    const who = actor ? " by " + actor : "";
    if (kind === "buy") {
      msgs.push(list.length === 1
        ? { actor, title: "New buy: " + money(total), body: (list[0].item || "Buy") + who, tag: "buy-" + list[0].id }
        : { actor, title: plural(list.length, "new buy") + ": " + money(total), body: list.map((r) => r.item || "Buy").slice(0, 3).join(", ") + who, tag: "buy-" + list[0].id });
    } else {
      const traded = list.every((r) => r.kind === "traded");
      const verb = traded ? "Traded" : "Sold";
      msgs.push(list.length === 1
        ? { actor, title: verb + ": " + (list[0].item || "a card") + (list[0].amount != null ? " | " + money(total) : ""), body: (traded ? "Trade" : "Sale") + who, tag: "sale-" + list[0].id }
        : { actor, title: verb + " " + plural(list.length, "card") + (total ? " | " + money(total) : ""), body: list.map((r) => r.item || "Card").slice(0, 3).join(", ") + (list.length > 3 ? " +" + (list.length - 3) + " more" : "") + who, tag: "sale-" + list[0].id });
    }
  }

  webpush.setVapidDetails("https://milakuang.github.io/Izea-Ozone/", Deno.env.get("VAPID_PUBLIC_KEY")!, Deno.env.get("VAPID_PRIVATE_KEY")!);
  const { data: subs } = await sb.from("push_subs").select("*");
  const dead: string[] = [];
  let sent = 0;
  await Promise.all((subs || []).flatMap((s: any) => msgs
    // the person who made the change does not get their own notification
    .filter((m) => !m.actor || m.actor !== s.member_name)
    .map(async (m) => {
      try {
        await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, JSON.stringify({ title: m.title, body: m.body, tag: m.tag, url: "./" }), { TTL: 86400, urgency: "high" });
        sent++;
      } catch (e: any) {
        if (e && (e.statusCode === 404 || e.statusCode === 410)) dead.push(s.endpoint);
      }
    })));
  if (dead.length) await sb.from("push_subs").delete().in("endpoint", [...new Set(dead)]);
  await sb.from("notify_q").delete().lt("created_at", new Date(Date.now() - 7 * 864e5).toISOString());
  return new Response(JSON.stringify({ events: rows.length, sent }), { headers: { "Content-Type": "application/json" } });
});
