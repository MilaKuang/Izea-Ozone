# Consigner portal setup (version 99)

The consigner portal lives at `/partner/`. It's a separate area from the Repack Ledger, with its own logins, weeks, numbers, payouts and CSVs. Nothing in it writes to the ledger's weeks, spend or settlement.

- **Admins** are the three Repack Ledger logins: Alex, Mila and Izea. After signing in they pick Repack Ledger or Consigner portal. They can tick "Always open my choice on this phone" to skip the picker.
- **Consigners** only ever open their portal. If one signs in at the main address, they get sent to `/partner/`. Row level security keeps them out of every ledger table, other consigners' rows and admin settings.
- **Slabs and singles.** Singles come in as a Collectr CSV, one lot per category (consign-24.sql). The Collectr total is an estimate; an admin enters the TCGplayer machine total at QC and that is what gets paid.

## Files to put in GitHub

| File I sent | Where it goes in the repo | New or changed |
|---|---|---|
| consign.sql | consign.sql | new |
| consign-2.sql | consign-2.sql | new (update for PSA from psacard.com; already in consign.sql) |
| partner-index.html | partner/index.html | new (make the `partner` folder) |
| partner-manifest.webmanifest | partner/manifest.webmanifest | new |
| theme.css | theme.css | new |
| theme.js | theme.js | new |
| index.html | index.html | changed (area picker, consigner redirect, new look) |
| sw.js | sw.js | changed (v99, caches the portal) |
| pricer.py | pricer.py | changed (reads PSA cert pages and Card Ladder for consigner slabs first) |
| consign-admin-index.ts | supabase/functions/consign-admin/index.ts | new |
| consign-notify-index.ts | supabase/functions/consign-notify/index.ts | new |
| SETUP-PARTNERS.md | SETUP-PARTNERS.md | new |

`supabase/functions/consign-catalog/index.ts` is on the branch too. It's only for singles, so skip it until singles are turned on.

## 1. Run the migration

1. Open consign.sql and replace `PASTE_NOTIFY_SECRET` near the bottom with your NOTIFY_SECRET. Use the same value as in upgrade-12.sql and the Edge Function secrets.
2. Go to Supabase > SQL Editor > New query, paste the whole file and press Run. You can run it more than once safely.

It adds:
- profiles
- the 4 buy categories (both slab categories on, both singles off)
- claims, items, payouts and repacker sales
- the Card Ladder request queue
- phone notifications
- the database rules for all of it

A PSA cert can only be in one unfinished claim across every consigner. Once a claim is paid, denied or returned, the slab can be submitted again (for example after it's bought back). A unique index enforces this, so the app can't skip it.

## 2. Edge Functions

Both use secrets you already have. The psa-lookup function is not used by the portal: PSA details come from the pricer computer reading psacard.com cert pages, the same way "run PSA" does.

1. **consign-admin (new):** Deploy a new function > Via editor, name it exactly `consign-admin`, paste consign-admin-index.ts and deploy. Leave **Verify JWT on**. It creates consigner logins, sets their passwords and turns logins off. It checks the caller is an admin before doing anything.
2. **consign-notify (new):** name it exactly `consign-notify`, paste consign-notify-index.ts and deploy. Then turn **Verify JWT off**. The database calls it with NOTIFY_SECRET.

### VAPID keys for push

The portal reuses the Repack Ledger's push keys. It needs these secrets in Edge Functions > Secrets: `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` and `NOTIFY_SECRET`. You set them for version 77, so there's nothing new to add.

If you ever make new keys:
1. Run `npx web-push generate-vapid-keys`.
2. Save both keys as secrets.
3. Replace `VAPID_PUBLIC` in both index.html and partner/index.html with the new public key.

**iPhone:** push only works when the app is added to the Home Screen and opened from there, on iOS 16.4 or newer. On the consigner's phone: Safari > Share > Add to Home Screen, open Consign from the Home Screen, then go to Profile > Notifications.

## 3. Card Ladder computer

Replace pricer.py on the pricer computer with the new one and restart it (`python pricer.py`). Nothing else changes.

Slabs that consigners scan are handled before the ledger's own slabs, because someone is waiting on the estimate. For each one, the pricer:
1. Opens the slab's psacard.com cert page in a second tab of its Chrome and reads the name, grade and photos. Reads are 4 seconds apart. If PSA's security check blocks it, it waits an hour before reading again.
2. Looks up the Card Ladder value and recent sales.

The database picks the value from what Card Ladder returns:
- **Pokemon slabs:** the green value if it's under $250, otherwise the lowest of the last 3 sales.
- **Dragon Ball slabs:** the green value.

If the computer is off, slabs show "Checking PSA and Card Ladder" and fill in by themselves once it's back on. Admins can also set an estimate by hand. A slab whose PSA page couldn't be read shows "PSA details missing" in Review, so you can check it there.

## 4. Upload and create the first consigner

1. Upload the files from the table above. Bump nothing else: sw.js is already v99.
2. Open the app and sign in as an admin. Pick **Consigner portal**.
3. Go to Overview > **Add consigner**. Enter their name, email, payout method and the temporary password it suggests, then tap **Create login**.
4. Tap **Copy message** and send it to them. The message has the link (`.../partner/`), their email and the password.
5. They open the link on their phone, sign in, set their payout method in Profile, and Add to Home Screen.

Sign-up stays off for everyone. Only admins can make logins.

## How it runs week to week

1. **The consigner scans** a PSA slab (or types the cert). They see Eligible with the market value, pay % and estimated buyout, or the exact rule it failed. They add slabs to a claim, pick Ship (with tracking) or Drop-off, and submit. Admins get a push.
2. **Review:** approve or deny each slab, with a reason. Only approved slabs go on.
3. **Pickup:** go to Intake & QC > **Scan a pickup**, pick the consigner and scan every slab they hand you.
   - Each scan ticks off the cert it matches.
   - Certs that weren't submitted (or were submitted by someone else) show in red.
   - At the end you see what's missing. Tap **Mark received** for the ones that matched.
4. **QC:** pass with a QC price (Card Ladder button, or type it), or fail it. A failed slab is returned with no payout.
5. **Repacker sale:** LastPack files go in Menu > **Drop off from LastPack**. For Triumph, go to Payouts > **Import Triumph CSV**.
   - Run consign-19.sql once. It includes update 18.
   - When LastPack pays us, log it in Drop off > Payments. Consigner payouts for those slabs are on hold until then.
   - Drop off > To check lists slabs we sent that aren't in LastPack's file. A slab counts as sent when its CSV is exported from Send to LastPack or from the portal.
   - Each consigned slab the repacker accepted gets locked at the repacker's value.
   - The consigner gets their category % of that value (87% for Pokemon slabs) and a "Sold, payout locked" push.
   - Admins see what the repacker paid us, what the consigner gets, and our profit. Consigners never see the repacker amount or the profit; those live in an admin-only table.
   - The rate is editable on the import screen and remembered. It is kept in the members-only settings table, never in this repo.
6. **Pay:** Payouts > Locked > **Pay**. Enter the amount and date only once the money is actually sent, and set Paid by (Ozone by default, or Ferex). The consigner gets a push.

Weeks start on the day set in Consigner portal > Settings (copied from the ledger's reset day). Claims stay in the week they were submitted in, and history is kept forever. Every list exports to CSV: the consigner's own claims from Profile, and everything (filtered by consigner, week, category and status) from Settings > Export.

## Test checklist: consigners can't reach admin data

Make a test consigner (Add consigner, for example test@yourdomain.com), then do these steps on a phone or in a private browser window.

1. Sign in at the **main address** as the consigner. You should land on `/partner/`, never the ledger.
2. Type `.../index.html?ledger=1` into the address bar. You should land on `/partner/` again.
3. In the portal you should see only the Home, Scan, My cards and Profile tabs. There's no Overview, Review or Settings, and no other consigner's slabs.
4. Scan or type a BGS or CGC cert. It should say "PSA only". Type a PSA 6 cert. It should say "PSA 7 or higher only".
5. Submit a slab. Then sign in as a **second** test consigner and try the same cert. It should say "This cert is already in a claim that is not finished yet". Once that slab is paid, denied or returned, it can be submitted again.
6. Database check: in the SQL Editor, run the following with the test consigner's id. Find it in Authentication > Users.

```sql
set role authenticated;
set request.jwt.claims = '{"sub":"PASTE-CONSIGNER-USER-ID","email":"test@yourdomain.com"}';
select 'cards' t, count(*) from cards union all select 'weeks', count(*) from weeks
union all select 'spend', count(*) from spend union all select 'payouts', count(*) from payouts
union all select 'members', count(*) from members union all select 'settings', count(*) from settings
union all select 'audit', count(*) from audit union all select 'psa_cache', count(*) from psa_cache
union all select 'consign_settings', count(*) from consign_settings union all select 'consign_sales', count(*) from consign_sales
union all select 'other consigners', count(*) from profiles where id <> auth.uid()
union all select 'other consigners items', count(*) from consign_items where consigner_id <> auth.uid();
select close_week('test');  -- must fail: not allowed
update consign_items set status = 'approved';  -- must change 0 rows
reset role;
```

Every count must be 0. `close_week` must say "not allowed".

7. Check the admin side: sign in as Alex, open Consigner portal > Overview, tap the test consigner > **View portal**. You should see exactly what they see, read-only.
8. Clean up: tap the test consigner > Turn off login.

## Turning singles on later

Singles are already modelled: categories, rules, the weekly per-SKU limit of 3 and a TCGplayer catalog. To turn them on:
1. Deploy `consign-catalog`.
2. Schedule it daily.
3. Add the singles search screen to the portal.
4. Switch the categories on in Settings.
