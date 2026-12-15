// PSA cert lookup for Repack Ledger and the consigner portal.
// Keeps your PSA token secret on Supabase, checks the caller is on the members list or an active consigner,
// caches results so repeat lookups do not use your daily PSA calls, and returns the slab photos.
// Consigners get a daily cap on new (uncached) lookups, set in the consigner admin settings.
import { createClient } from "npm:@supabase/supabase-js@2";

function encodeBase64(bytes: Uint8Array): string {
  let bin = "";
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(bin);
}

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (body: unknown) =>
  new Response(JSON.stringify(body), { headers: { ...cors, "Content-Type": "application/json" } });

const API = "https://api.psacard.com/publicapi/cert/";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const caller = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: member } = await caller.rpc("is_member");
    let consigner: string | null = null;
    if (member !== true) {
      const { data: isC } = await caller.rpc("c_is_consigner");
      const { data: u } = await caller.auth.getUser((req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, ""));
      if (isC !== true || !u?.user) return reply({ error: "Not allowed. Sign in first." });
      consigner = u.user.id;
    }
    // the cache is read and written with the server key, so consigners never see it directly
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

    const token = (Deno.env.get("PSA_TOKEN") ?? "").trim().replace(/^bearer\s+/i, "").replace(/^["']|["']$/g, "");
    if (!token) return reply({ error: "PSA_TOKEN secret is not set in Supabase Edge Function secrets." });

    const body = await req.json().catch(() => ({}));
    const cert = String(body.cert ?? "").replace(/\D/g, "");
    // consigners get photo links only (lighter on phone data); members get the photos themselves as before
    const wantImages = body.images !== false;
    if (!cert) return reply({ error: "No cert number" });

    const headers = { Authorization: "bearer " + token };
    const { data: cached } = await sb.from("psa_cache").select("*").eq("cert", cert).maybeSingle();
    let info = cached?.info ?? null;
    let imgs: { front: boolean; url: string }[] | null = cached?.images ?? null;

    if (!info && consigner) {
      const { data: cap } = await sb.from("consign_settings").select("psa_daily_cap").eq("id", 1).maybeSingle();
      const since = new Date(Date.now() - 864e5).toISOString();
      const { count } = await sb.from("consign_psa_log").select("id", { count: "exact", head: true }).eq("user_id", consigner).gte("ts", since);
      if ((count ?? 0) >= (cap?.psa_daily_cap ?? 20)) {
        return reply({ error: "You've reached today's limit for new cert lookups. Try again tomorrow, or add it and we'll fill in the details.", limit: true });
      }
    }

    if (!info) {
      const r = await fetch(API + "GetByCertNumber/" + cert, { headers });
      const text = await r.text();
      const said = " (PSA " + r.status + ": " + (text.replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim().slice(0, 160) || "empty reply") + ")";
      if (r.status === 429) return reply({ error: "PSA says the daily lookup limit is reached" + said });
      if (r.status === 401 || r.status === 403) return reply({ error: "PSA rejected the token. Check PSA_TOKEN" + said });
      if (!r.ok) return reply({ error: "PSA lookup failed" + said });
      let j: any;
      try { j = JSON.parse(text); } catch { return reply({ error: "PSA sent an unexpected reply" + said }); }
      if (j?.IsValidRequest === false || !j?.PSACert) return reply({ error: j?.ServerMessage || "No PSA data for cert " + cert });
      info = j.PSACert;
      if (consigner) await sb.from("consign_psa_log").insert({ user_id: consigner, cert });
    }

    if (wantImages && imgs === null) {
      imgs = [];
      const r = await fetch(API + "GetImagesByCertNumber/" + cert, { headers });
      if (r.ok) {
        const j = await r.json().catch(() => []);
        imgs = (Array.isArray(j) ? j : [])
          .map((x: any) => ({ front: !!x.IsFrontImage, url: String(x.ImageURL || "") }))
          .filter((x) => x.url.startsWith("https://"));
      }
    }

    await sb.from("psa_cache").upsert({ cert, info, images: imgs, fetched_at: new Date().toISOString() });

    if (consigner) {
      const urls = (imgs || []).slice().sort((a, b) => Number(b.front) - Number(a.front)).map((x) => x.url);
      return reply({ cert, info, urls, cached: !!cached });
    }

    const images: { front: boolean; type: string; data: string }[] = [];
    if (wantImages && imgs) {
      for (const im of [...imgs].sort((a, b) => Number(b.front) - Number(a.front)).slice(0, 2)) {
        try {
          const r = await fetch(im.url);
          if (!r.ok) continue;
          const buf = new Uint8Array(await r.arrayBuffer());
          if (buf.length > 6_000_000) continue;
          images.push({ front: im.front, type: r.headers.get("content-type") || "image/jpeg", data: encodeBase64(buf) });
        } catch { /* skip this image */ }
      }
    }
    return reply({ cert, info, images, cached: !!cached });
  } catch (e) {
    return reply({ error: "Lookup failed: " + String((e as Error)?.message ?? e) });
  }
});
