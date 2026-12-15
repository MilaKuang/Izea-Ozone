// Consigner portal: keeps the singles catalog (cards, TCGplayer product IDs, market and lowest-listing prices) up to date.
// Data comes from tcgcsv.com, which republishes TCGplayer's catalog and prices once a day (around 20:00 UTC).
// Deploy as an Edge Function named exactly "consign-catalog" with "Verify JWT" turned OFF
// (it checks for an admin sign-in or the NOTIFY_SECRET header itself).
// Each call syncs a batch of sets and answers { remaining }; the app's "Sync now" button and the daily
// schedule in SETUP-PARTNERS.md keep calling until remaining is 0.
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-notify-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (body: unknown) => new Response(JSON.stringify(body), { headers: { ...cors, "Content-Type": "application/json" } });

const BASE = "https://tcgcsv.com/tcgplayer";
// Pokemon (English) and Dragon Ball Super Fusion World. Pokemon sets before 2020 are skipped (Sword & Shield started Feb 2020).
const CATS = [
  { id: 3, game: "pokemon", from: "2020-01-01" },
  { id: 80, game: "dbfw", from: "2000-01-01" },
];
const BATCH = 8;

const get = async (url: string) => {
  const r = await fetch(url, { headers: { "User-Agent": "RepackLedger-ConsignerPortal/1.0" } });
  if (!r.ok) throw new Error(url + " answered " + r.status);
  return r.json();
};
const ext = (p: any, key: string) => String((p.extendedData || []).find((x: any) => x.name === key)?.value ?? "").trim();

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
    if (req.headers.get("x-notify-secret") !== Deno.env.get("NOTIFY_SECRET")) {
      const caller = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
        global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
      });
      const { data: admin } = await caller.rpc("c_is_admin");
      if (admin !== true) return reply({ error: "Only admins can sync the catalog." });
    }
    const b = await req.json().catch(() => ({}));

    // when tcgcsv last refreshed its data; a set synced before that is out of date
    let fresh = new Date(Date.now() - 864e5);
    try {
      const t = await (await fetch("https://tcgcsv.com/last-updated.txt")).text();
      const d = new Date(t.trim());
      if (!isNaN(+d)) fresh = d;
    } catch { /* fall back to one day */ }

    // the list of sets, once per run
    const { count: known } = await sb.from("consign_catalog_groups").select("group_id", { count: "exact", head: true });
    if (b.start || !known) {
      for (const c of CATS) {
        const j = await get(BASE + "/" + c.id + "/groups");
        const rows = (j.results || [])
          .filter((g: any) => String(g.publishedOn || "").slice(0, 10) >= c.from)
          .map((g: any) => ({ group_id: g.groupId, category_id: c.id, name: g.name, abbr: g.abbreviation || "",
                              published: String(g.publishedOn || "").slice(0, 10) || null, modified: g.modifiedOn || null }));
        for (let i = 0; i < rows.length; i += 500) await sb.from("consign_catalog_groups").upsert(rows.slice(i, i + 500));
      }
    }

    const { data: todo } = await sb.from("consign_catalog_groups").select("*")
      .or("synced_at.is.null,synced_at.lt." + fresh.toISOString()).order("published", { ascending: false }).limit(BATCH);
    let cards = 0;
    for (const g of todo || []) {
      const c = CATS.find((x) => x.id === g.category_id)!;
      const [pj, rj] = await Promise.all([get(BASE + "/" + g.category_id + "/" + g.group_id + "/products"), get(BASE + "/" + g.category_id + "/" + g.group_id + "/prices")]);
      const prods = new Map<number, any>();
      for (const p of pj.results || []) if (ext(p, "Number")) prods.set(p.productId, p); // cards have a number; sealed products do not
      const rows: any[] = [];
      for (const pr of rj.results || []) {
        const p = prods.get(pr.productId);
        if (!p) continue;
        const printing = pr.subTypeName || "Normal";
        rows.push({
          sku: p.productId + ":" + printing, product_id: p.productId, printing, category_id: g.category_id, game: c.game,
          group_id: g.group_id, set_name: g.name, set_code: g.abbr || "", released: g.published, name: p.name,
          number: ext(p, "Number"), rarity: ext(p, "Rarity"), image_url: p.imageUrl || null, url: p.url || null,
          market: pr.marketPrice ?? null, low: pr.lowPrice ?? null, priced_at: fresh.toISOString(),
        });
      }
      for (let i = 0; i < rows.length; i += 500) {
        const { error } = await sb.from("consign_catalog").upsert(rows.slice(i, i + 500));
        if (error) throw new Error("Saving " + g.name + ": " + error.message);
      }
      cards += rows.length;
      await sb.from("consign_catalog_groups").update({ synced_at: new Date().toISOString(), product_count: rows.length }).eq("group_id", g.group_id);
    }

    const { count: remaining } = await sb.from("consign_catalog_groups").select("group_id", { count: "exact", head: true })
      .or("synced_at.is.null,synced_at.lt." + fresh.toISOString());
    if (!remaining) await sb.rpc("consign_catalog_refresh");
    return reply({ synced: (todo || []).length, cards, remaining: remaining ?? 0, data_from: fresh.toISOString() });
  } catch (e) {
    return reply({ error: "Catalog sync failed: " + String((e as Error)?.message ?? e) });
  }
});
