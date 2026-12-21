# Repack Ledger setup (about 15 minutes, one time)

1. Create a free project at supabase.com. Pick a strong database password and save it.
2. Open setup.sql in a text editor. Change the three example emails in the members list to the real emails of Izea, Mila and Alex (lowercase). Only these emails can see or change data.
3. In Supabase go to SQL Editor, New query, paste the whole edited setup.sql, press Run. It should finish with "Success".
   Already ran an earlier setup.sql? Do not run it again. Run upgrade.sql instead (adds trades and photos to your existing database).
4. In Supabase go to Authentication, Users, Add user, Create new user. Make one user per person with the same email as in the members list, and tick Auto Confirm User. Give each a password (they can change it in the app).
5. Authentication, Sign In / Providers: turn OFF "Allow new users to sign up". Authentication, URL Configuration: set Site URL to the address where you host the app (needed for the Forgot password link).
6. Project Settings, API: copy the Project URL and the anon public key into config.js.
7. Upload the whole folder to Vercel (or any static host that uses https). Open the link on each phone, sign in, then Add to Home Screen (Share menu on iPhone, browser menu on Android).

Notes
- Everyone sees the same live data. Edits appear on other phones within a second or two.
- "Added by" and "Last edited by" are set by the database from the signed-in email, so they cannot be faked. The Activity tab is read-only for everyone.
- Weeks close for everyone at once. Closed weeks stay in History.
- Back up now and then: Settings, Export backup. Supabase also keeps daily backups on paid plans.

Trades, photos and sale percentages
- Photos: on any card, buy (spend) or payout tap Take photo or Choose photo. They are stored privately and only signed-in members can see them. Photos are shrunk on the phone before upload.
- Trades: open the card, set Status to "Traded to a customer", enter the trade value and any cash received, then tap Add received card for each card you got. Only the cash is split between partners. Received cards show a Trade-in badge and are linked to the slab you gave up.
- Selling at a different percentage: set Status to "Sold for cash" and tap 88, 90, 92 or 94 (or type any percent, or the sale price). The partner split can change on every sale. The consignor rate is set per card.
- Selling many at once: on the Cards tab tap Sell many, tick the cards (or Select all), tap Sell at %. Pick a percent or type one total price for the lot (it is spread across the cards by market value). One payout per partner is recorded, and cards owned by one partner pay that partner in full.
- The Summary tab shows your average sold % of market value, so you can see how close you stay to 90-94%.
- Deleting a saved week: History, tap the ... on a week (or open it and scroll to Manage), Delete week. It shows what will be removed, offers a full-week CSV download first, and asks you to tick a box before deleting. Only saved weeks can be deleted, never the current one.
- Renaming a saved week: same ... menu, Rename week.
- Cards tab: sort (newest, value, name, longest in stock) and filter by owner. Each card shows how many days it has been in stock, and turns amber after 14 days.

## Update 2 (week deletion)
If you set up the database before this update, run upgrade-2.sql once (SQL Editor, New query, paste, Run). Deleting works without it, but with it each deletion is one clean line in Activity instead of one line per card.

## Update 3 (profile photos, PSA lookup)
Run upgrade-3.sql once (SQL Editor, New query, paste, Run). It adds profile photos and a cache for PSA lookups. Safe to run more than once.

- Profile photo: tap your circle at the top right, Add photo.
- Who is online: the small stack of faces next to your photo shows who has the app open. Tap it to see which tab each person is on.
- Press and hold a card to start selecting. Swipe a sheet down to close it.
- Closing a week now asks a second time before it happens.

## PSA lookup (optional, free)
Fills in the card name and grade from the cert number and adds PSA's front and back slab photos.

1. Get a PSA API token: sign in at psacard.com/publicapi (make a free PSA account if needed) and copy the access token it gives you. Keep it private.
2. In Supabase open Edge Functions and create a new function in the browser editor. Name it exactly psa-lookup. Delete the sample code, paste everything from psa-lookup.ts, and deploy.
3. In that function's settings, turn off JWT verification. The function checks the members list itself, so only your three logins can use it.
4. In Edge Functions, Secrets, add a secret named PSA_TOKEN with your token as the value.
5. Make sure upgrade-3.sql has been run.

Using it: in Add card or Edit card, type or scan the cert and tap PSA. In Scan certs, leave "Look up PSA name, grade and slab photos" ticked and each scan fills itself in. On the Cards tab, the Needs details filter has "Fill missing names from PSA".

Limits: PSA's free plan allows 100 calls a day. A new cert uses 2 (details and photos), so about 50 new certs a day. Looking up the same cert again uses none, because results are cached.

## Update 4 (Triumph status, two imports, better camera)
Run upgrade-4.sql once (SQL Editor, New query, paste, Run). Safe to run more than once.

- Each card can be Not sent, Pending at Triumph, Accepted by Triumph (technically sold, Triumph owes the payout) or Rejected by Triumph. Sold and Traded mean a customer bought it.
- Import CSV now asks which kind: "New cards we got" adds cards; "What Triumph accepted" updates the status of cards already in this week and adds nothing unless you tick the box.
- Set the status by hand in the card form, or select cards (press and hold) and tap Set Triumph status.
- Camera: Scan uses a sharper live camera. If it will not read, tap Photo of label (or Take a photo instead) and the app reads the barcode or the QR code on the back from the photo.

## Version 15
- Camera: tap Scan, then fit the QR code (back of the slab) or the front barcode inside the box. It reads on its own, or tap the round button to snap a photo and read it. Use the phone camera instead is still there as a backup.
- Activity shows This week by default. All time shows earlier weeks. The log is never deleted, so the full history stays.

## Update 5 (repackers and weekly activity reset)
Run upgrade-5.sql once (SQL Editor, New query, paste, Run). Safe to run more than once.

- Repackers: each card's repacker status now says which repacker (Triumph or LastPack). Existing statuses become Triumph. Edit the list in Settings, Business settings, Repackers.
- Imports ask which repacker a file is from. Summary shows what each repacker owes.
- Closing a week clears the activity log by default (untick it to keep it, or download it as a CSV first).
- Settings shows roughly how much photo storage you use. New photos are saved smaller to save space.

## Version 20: read the card name from the label (free, no PSA account)
Upload the whole ocr folder to GitHub too (it holds the on-phone text reader, about 15 MB). On a computer, open the repo, Add file > Upload files, and drag the ocr folder in so the files land in ocr/.

- In Scan certs, fit the slab's FRONT label inside the box and tap. The app reads the cert number and the card name (year, set, card, number, grade) and saves the card. The first scan downloads the reader once; after that it works fast and offline.
- Scanning a card that is already in the week but has no name fills in the name.
- Turn it off in the scanner's options chip (Read the card name from the front label).
- The QR code on the back only has the cert number, so scan the front to get the name.

## Version 21
Card names are cleaner. The reader keeps only words it is confident about, needs the label's year to accept a name, and takes the grade from the grade word (MINT = 9). Scanning the back of a slab now saves the cert with no name. Scan the front afterwards and the name fills in.
Upload index.html and sw.js. No database update, and the ocr folder is unchanged.

## Version 26
- Still owed = what each partner spent + half the profit for the week - what they have already been paid.
- Money tab: "Profit this week" box (sales so far + unsold slabs at payout - total spent).
- Payouts are only added by hand. "Both, split 50/50" pays each partner half.
- Edit many: select cards (sold or not) and change sold / not sold, sale %, repacker status, consignor % or owner.
- Cards > Sold filter shows sales, cash in and average % of market at the top.
- Close week lets you pick which unsold slabs carry over; carried slabs drop out of the week they left.
- Buys and Payouts have partner filters. The list stays where you were after edits. Forms move above the keyboard.
Run upgrade-6.sql in Supabase, then upload index.html and sw.js.

## Version 35
- Close week: pick unsold slabs to keep selling. They stay part of that week and show in Cards under "From earlier weeks" with a "Week of" tag. This week's numbers ignore them.
- When one sells, the sale counts toward the week it came from.
- Money tab shows a box for each past week until its slabs are sold and both partners are owed $0, with Open week and Add payout.
- History weeks are editable: tap a slab to mark it sold, add or edit payouts.
- Partner cards: "Owed from sales so far" (big) and "If everything sells".
Upload index.html and sw.js. Needs upgrade-6.sql (already run for v26). No new SQL.

## Version 36
- Week bar at the top of Cards, Money and Summary: arrows to step between weeks, tap the name to pick any week. Each week shows its status (This week, slabs still selling, Owed, Settled). Past weeks show a "Viewing a past week" bar.
- Login: Remember email, Stay signed in, Use Face ID to unlock. Face ID locks the app on open and after 5 minutes away; 3 misses offers password sign in. Settings > Face ID lock turns it on or off. Sign out turns it off.
- Short launch animation on a fresh start.
- Export a week as a ZIP: the full CSV plus photos/cards, photos/buys and photos/payouts. Export & delete warns when a week is not settled.
Upload index.html and sw.js. No new SQL.

## Version 37
- Design pass: slimmer New week nudge (Cards and Summary only, can be hidden for the day), compact Cards header so slabs show sooner, inline Bulk / Edit many / Import buttons, owner tag only when one partner owns a slab, partner cards fit on one line, losses read clearly in the green headers with a LOSS tag, loading skeleton.
Upload index.html and sw.js.

## Version 53

- Triumph import stays: Import CSV > What a repacker accepted > Triumph (and New cards we got) read Triumph exports as before. LastPack files are recognized by their own columns, so the two never mix.
- What a repacker accepted now also works on past weeks: it updates that week's slabs. Certs that belong to a different week are left alone instead of being added again.
- No SQL changes.

## Version 52

- Scanning keeps a photo of each slab on its card (the picture taken at the snap, or the photo you picked with Photo of label). Turn it off in the scan options. Photos are uploaded in the background; with no signal they wait and upload once the card itself is uploaded, as long as the app stays open.
- Add card: adding a photo of the slab reads the cert and card name and fills them in if they are blank. The photo stays on the card.
- Photos use Supabase storage (about 200-300 KB each; the free plan's 1 GB holds roughly 3,000-5,000).
- No SQL changes.

## Version 51

- Past weeks now have Scan certs and Add card, for slabs that were missed. While viewing a past week, new cards go into that week (dated on its last day) and the screens say which week, e.g. "Add card to Nov 21 - 24". This week works as before.
- No SQL changes.

## Version 50

- LastPack import only takes rows LastPack dated inside the week you are viewing (this week runs from its start to today; a past week uses its own dates). Rows from other dates are skipped, with a checkbox to include every row if needed.
- No SQL changes.

## Version 49

- Reads LastPack's "my consignment claims" CSV. Use Import CSV > What sold (or What a repacker accepted > LastPack); the app recognizes the file by its columns.
- Rows under an APPROVED section are marked sold at LastPack's value x their rate (92% by default; change it on the import screen and it is remembered), dated the day LastPack approved them, with LastPack as the repacker. Market value is set to LastPack's value and the % to their rate.
- Works across weeks: each slab is marked sold in the week it belongs to.
- A cert the scanner misread is fixed when the app has part of it on the same card (e.g. 871237 becomes 79871237).
- Slabs already sold are left alone unless you tick the box to set their sale price from LastPack's value. Certs not in the app and rows in other sections are listed and left alone.
- No SQL changes.

## Version 48

**Run upgrade-7.sql in Supabase first** (SQL Editor > New query > paste > Run). It adds the table the Card Ladder requests use.

### Card Ladder from the app

Anyone can tap **Card Ladder** on the Cards tab to have a computer fill in Card Ladder values for this week's unsold slabs (only the ones with no value, or all of them). The sheet shows whether the pricer computer is on, live progress while it works, and afterwards what changed, which certs Card Ladder did not have, and slabs whose recent sales are 25% or more off the Card Ladder value.

Set up the pricer computer once (any computer that stays on, with Google Chrome and Python 3):

1. Install Python 3 from python.org if needed (on Windows, tick "Add python.exe to PATH" in the installer).
2. Download pricer.py from the repo (github.com/MilaKuang/Izea-Ozone) into a folder, open PowerShell there and run:
   pip install playwright
   python pricer.py
3. It asks for your Repack Ledger email and password (the password is not saved) and a name for the computer.
4. A Chrome window opens on Card Ladder. Sign in to Card Ladder there, then press Enter in PowerShell. It remembers both from then on.
5. Leave PowerShell and that Chrome window open (it can be minimized). The computer must not sleep. Ctrl+C stops it; run python pricer.py again to restart.

It also prices new slabs on its own: it checks this week every few seconds for unsold slabs with no value and looks them up, so a scan usually has its value within 15 seconds without anyone tapping the button. A cert Card Ladder does not have is retried after 12 hours. To turn that off and only price when asked: python pricer.py --no-auto

If Chrome will not start, run  python -m playwright install chromium  once. To forget the Repack Ledger sign-in: python pricer.py --signout

The Repack Ledger app does not need to be open on that computer. Values are saved under the account you signed in with, so they show in Activity like any other edit.

### Week picker

- This week is pinned at the top, older weeks are grouped by month with each month's weeks and profit.
- Filters: All, Needs attention (still selling or someone is owed), Settled.
- Search by date ("nov 18", "10/"), or by a card name or cert to find which week a slab is in.
- The week bar uses shorter names like "Nov 18 - 21".

## Version 47

- Import CSV has a new "What sold" option, and past weeks now have an "Import what sold" button.
- The file needs a cert column. Sale price and sold date columns are used if they are there. Title rows above the header are fine.
- Slabs with no price in the file are set at a % of market or a total (split by market value).
- A slab from another week (for example one still selling from an earlier week) is marked sold in its own week.
- Slabs already sold are skipped; tick the box to update their sale price from the file instead.
- No SQL changes.

## Version 46

- Swipe a photo down to close it. A short drag springs back. Tapping the dark area and the Close button still work.
- No SQL changes.

## Version 45

- Works with no signal. Edits, sales, buys, payouts, new cards and deletes are saved on the phone, shown right away, and upload by themselves when signal is back. A "changes waiting to upload" box shows what is pending.
- Edits never overwrite each other. Each change uploads field by field. If someone else changed the same field while you were offline, theirs is kept and it shows under "Needs a decision" with Keep theirs or Use mine. A delete of something someone edited since also asks first.
- Still need signal: photos, closing or deleting a week, settings, PSA lookups.
- Scan to sell (Cards): scan the slabs a customer is buying, tap Sell, then mark them sold at a % of market or a total for the lot (split by market value).
- Fix: entering a lot total in Edit many could block Apply because the % got two decimals.
- No SQL changes.

## Version 44

- Offline scanning. With no signal, scans (cert and card name) are saved on the phone and listed in a "waiting to upload" box at the top of Cards. They upload to the current week by themselves when signal is back, or with Upload now. Certs already in the week are skipped.
- The app opens with no signal using the last saved data, so scanning works even if it was closed.
- The card name reader is kept in its own cache, so it works offline after it has loaded once.
- No SQL changes.

## Version 43

- Live sync reconnects by itself. A dropped connection is rebuilt within a few seconds, and coming back to the app after more than 20 seconds always reconnects with a fresh sign-in token. No more reopening the app to fix "Not connected".
- No SQL changes.

## Version 42

- Owed from sales so far: sales money first pays each partner back what they spent (split by how much each spent). Once all spending is back, the rest is profit split in half. No sales means $0 owed.
- Cards headers show Market value and After % side by side.
- Flags: slabs below PSA 7 (grade read from the name) or with a cert below 70000000 get a red tag, and a Flagged filter appears.
- Scanning snaps by itself when the label is held still for about a second (turn it off in scan options). Empty space in the bottom panel also snaps.
- No SQL changes.

## Version 41
- Scanning: tap once and move on. The app grabs a quick burst after the tap, keeps the sharpest frame (or a full photo on phones that support it), freezes it on screen and reads the barcode, QR and label text from that snapshot.
- Card Ladder bridge: window.RepackBridge lets the Card Ladder pricer (Claude in Chrome, on a computer with the app open and signed in) read which slabs need values and write CL values straight back. No CSV.
Upload index.html and sw.js.

## Version 54: lots (slabs sold together)
1. Run upgrade-8.sql once in Supabase (SQL Editor > New query > paste > Run).
2. Cards > Edit many > pick 2+ slabs > Sold. "Sold together as one lot" is on by default from Scan to sell, and turns on when you type a lot total. Add a lot name and photos.
3. In Sold (and All), a lot shows as a blue box with its photo, total and % of market. Tap the box header to open the lot: rename, add a note or photos, or Ungroup.
4. In Edit many, tapping a lot's header selects all its slabs.
5. Marking a slab Not sold takes it out of its lot. CSV exports get a "Sold In Lot" column, and the ZIP has photos/lots.
Until upgrade-8.sql is run the app works as before, without the lot option.

## Version 55: trade cash counts as sales
The Sold header is now "Money received": only money that came in: sale prices plus cash from trades (it says how much came from trades). A traded slab's row shows the cash it brought in, with the trade value under it. Lot totals work the same way. The owed math already counted trade cash, so it doesn't change.

## Version 56: trades with several slabs and cash either way
1. Run upgrade-9.sql once in Supabase. It includes upgrade-8, so it is the only file needed.
2. Cards > select the slabs you're giving > Trade. Set each slab's trade value (starts at market), pick the cash (No cash | They paid | We paid, and who paid), and add the slabs you got (cert, name, market value).
3. Cash they add counts as money received, split across your slabs by trade value. Cash we add is saved as spending by whoever paid, so they get it back first from sales.
4. In Sold the trade shows as a purple box. Tap it to change the trade, add slabs you got later, or Undo it.
5. A single slab's sheet also has "Open as a full trade".

## Version 57: faster scanner that handles glare
- The scanner reads every camera frame in the background (zxing-cpp, a stronger barcode reader), so there is no waiting to hold still. The first clear frame wins.
- Glare on the slab plastic is evened out before reading, and the reader averages along the barcode's bars so glare spots and blur matter less.
- When glare covers the barcode, it reads the printed cert number instead. Two reads have to agree before it adds the slab, so a hidden digit cannot save a wrong cert. In Scan to sell, a read that matches a slab in the week counts right away.
- "Glare on the label | tilt it a little" shows when the label is washed out.
- The camera asks for 4K where the phone allows it, for more detail on the barcode.
- New files: scan-core.js, scan-worker.js and the scan/zxing-3.1.8 folder (about 1 MB, saved for offline use after the first load). If a phone cannot run it, the old reader takes over.

## Version 58: scan to find a slab
The search box on Cards has a Scan button. Hold a slab's label in the box and Cards opens with that slab found, switching to the week it is in if needed.

## Version 59: better card names when scanning
After the cert is read, the scanner watches the slab for about a second and reads the name off the sharpest, least-glared frame (the barcode reads fine on a blurry frame, the small name text does not). It says "Hold still to read the name". If the name still is not read, it keeps trying while the slab stays in the box.

## Version 61: singles and bought lots
1. Run upgrade-10.sql once in Supabase.
2. Cards > Buy a lot: enter the lot name, what you paid and who paid, then the cards. Each row is a Single (with condition) or a Slab (with cert). "From Collectr CSV" fills the rows from a Collectr export (name, set, number, condition, quantity, market price); graded cards come in as slabs.
3. What you paid goes in as spending (paid back first, as usual). Each card is its own row with its own market value and consignor %, paid out like slabs. The lot is not split into per-card costs.
4. Cards gets "Slabs", "Singles" and "Bought lots" filters. A bought lot shows as a box: what you paid, cards in it, market, and how much has come back so far. Tap it to open the buy, see the totals, or add more cards.
5. Link slabs you scanned normally to a buy from their card sheet ("Bought in") or with Edit many.

## Version 63: scan slabs into a lot
In Buy a lot (and Add cards to a buy), "Scan slabs" opens the scanner. Each slab it reads (cert and name) becomes a slab row in the lot; nothing is saved until you save the lot. Done brings you back with everything you typed still there.

## Version 64: no linking cards to buys
Cards are no longer linked to a specific buy. "Add a lot" adds many cards at once (singles and slabs, Collectr CSV, Scan slabs). Paid is optional there: fill it in to add the buy to spending, or add the buy on Money with its photos as usual. The "Bought lots" filter and the "Bought in" fields are gone; Slabs and Singles filters stay.

## Version 65: export selected certs
Cards > Edit many: select the slabs, then CSV. It downloads (or shares) a CSV with just the cert numbers of the selected slabs, one per line, in list order. Cards without a cert are left out.

## Version 66: scan to select
Cards > Scan to select: scan slabs already in the week. Select opens them in Cards already selected (then CSV exports their certs, Edit changes them). Pending selects them and opens Edit many with Pending picked, so you only choose the repacker and save.

## Version 68: All adds up
The All filter's total now counts sold slabs at what they sold for (including trade cash) and everything else at market value, so All = In stock + Pending + Accepted + Sold.

## Version 69: scanner freezes, steadier reads
- Fixes freezes during long scans: the scanner reuses a few canvases instead of making new ones for every read (iPhone Safari stalls once too much canvas memory is in use), OCR runs on a smaller image at most about once a second, and unused photo frames are released.
- If a phone cannot keep up with 4K video, the scanner drops to 1080p by itself.
- On phones that allow it (mostly Android), the camera lowers its exposure a little while glare is showing, and goes back when it clears.
- One clean line across a barcode is now enough (its checksum still guards the read), and a camera read must be a full 7-10 digit cert, so a partial barcode can no longer save a short wrong cert.

## Version 70: easier buys, duplicate checks, simple Summary
- Money > Buys and spend: search (note, amount, date), Show (all, with photos, no photos, possible duplicates), sort (newest, oldest, biggest, smallest). By date, buys are grouped per day with each day's count and total.
- Possible duplicates: buys with the same amount within 3 days, or with a photo that matches another buy's photo (each photo gets a small fingerprint, kept on the phone). Flagged buys show a warning; the buy's sheet lists the match with Open and Not a duplicate. Saving a new buy with the same amount as one within 3 days asks first, and adding a photo that matches another buy's photo warns.
- Summary: Total market this week x 90% (each slab's consignor %) - Cost = Profit (sold slabs at what they sold for), Avg we buy at (cost / total market), Avg we sell at (sale / market for sold slabs), and per partner Spent - Paid back = Still owed.

## Version 72: settled weeks, week names show
Run **upgrade-11.sql** once in Supabase (SQL Editor > New query > paste > Run). It adds two columns to weeks.
- Summary > Manage > **Mark settled**: everyone shows as owed $0 for that week, on every phone, and the week reads "Settled". **Undo settled** puts it back.
- A renamed week now shows its name in the week bar and the week picker. The current week can be renamed too.

## Version 73: slabs and singles separated
- Cards tab has a Slabs | Singles switch at the top once a week has singles. The total, counts, filters, list and "From earlier weeks" only show the side you picked. The app remembers your choice on each phone.
- Add card defaults to a single while you're on Singles.
- Summary splits Total market into Slabs and Singles.

## Version 74: cards added together are boxed
- Cards one person added in one go are boxed together in amber on the Cards tab: "Added together | name", the date and time, how many, market value and how many sold. "In one go" means each card was added within 3 minutes of the one before. Sold lots keep their blue box.
- Tap a box header to fold it up or open it again.

## Version 75: delete a lot
- Every "Added together" box (like a lot of singles from Add a lot) has a red trash button. It deletes all the cards in that box for everyone, with their photos.
- If a buy was saved at the same time (Add a lot with a price paid), the delete screen offers to delete that buy too. It's checked by default; uncheck it to keep the buy in spending.

## Version 76: fast saves, photos never lost
- Saving a buy or card with photos closes the sheet right away. Photos upload in the background, 4 at a time, with an "Uploading N photos..." pill.
- Each photo is kept on the phone until it's uploaded. If the app is closed or loses signal mid-upload, the photos finish uploading the next time the app opens (or when signal comes back).

## Version 77: phone notifications for new buys and sales
Everyone who turns it on gets a notification on their phone when someone else adds a buy or sells or trades a card, even with the app closed. A lot sold together comes as one notification. You don't get notified about your own changes.

One-time setup in Supabase:
1. Edge Functions > Secrets: add VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY and NOTIFY_SECRET (values were sent in chat; never put them in this repo).
2. Edge Functions > Deploy a new function > Via editor. Name it exactly notify. Paste everything from supabase/functions/notify/index.ts and deploy. Then open the function's settings and turn **Verify JWT** off (the database calls it with NOTIFY_SECRET instead).
3. SQL Editor: paste upgrade-12.sql, replace PASTE_NOTIFY_SECRET with the same NOTIFY_SECRET, and run it.

On each phone: tap Turn on on the Cards tab (or profile > Notifications). On iPhone the app must be added to the Home Screen and opened from there.

## Version 80: photos in Money
- Buys, spend and payouts with photos show the first photo as the thumbnail in the Money list (with a count when there's more than one). Tap the row to see them all.

## Version 80 (cont.): tap a photo to see it full screen
- In any buy, spend, payout or card form, tapping a photo opens it full screen instead of deleting it. The small x in the corner removes it, or use Remove photo in the full-screen view.
- In the Money list, tapping a photo thumbnail opens it full screen; tapping the rest of the row opens the entry.

## Version 81: Summary still owed
- Summary > Partners: Still owed = (Spent - Paid back) + Half of sold profit. Sold profit = money in from what sold minus this week's spend; it adds $0 until sales cover the spend.

## Version 82: Summary profit
- Summary: Profit = Total sold - Spent. Total sold is the money that came in from sales and trades this week. The market value and x consignor % lines stay above it for reference.

## Version 83: LastPack claims import fix
- LastPack's claims CSV now only reads rows with status "received", whatever section (repack) they went into. Every other status (confirmed, pending, rejected...) is ignored.

## Version 84: LastPack import uses every date by default
- The LastPack claims import now reads every "received" row in the file by default, whatever week you're looking at. Slabs already marked sold are skipped, so re-importing the same file is safe. Untick "Every date in the file" to limit it to the week you're viewing.

## Version 85: scanner fixes
- No more pop-up that froze the scanner. When the barcode won't read and the app falls back to the printed cert number, it now shows a card on the scan screen ("The printed number looks like 8451 2376") with **Add** and **Not it**. The camera keeps running behind it.
- A cert read only from the printed number is never added on its own when adding new slabs; you always check it first. When selling, finding or selecting, a printed number that matches a slab already in the app is used right away.
- A barcode has to read the same cert on two different frames before a new slab is added (about a tenth of a second), so one bad frame can't add a wrong cert.
- Two labels in the box (a stack of slabs): the one closest to the middle of the box wins.
- If the camera picture freezes or stops (a call, the app going to the background), the scanner restarts it by itself. A label reading that hangs is dropped after 8 seconds instead of locking the scanner.

## Version 86: PSA names and photos from psacard.com (on request)
- When you ask Claude to "run PSA", it opens psacard.com/cert in your Chrome, reads each slab's official PSA title, grade and PSA's own front and back photos of that exact slab, and writes them into the app (RepackBridge.psaTodo / RepackBridge.setPsa). No PSA API or daily limit involved.
- The name becomes PSA's title plus the grade, e.g. "2023 Pokemon Clb-Trading Card Game Classic Blastoise & Suicune ex Deck #003 Blastoise PSA 8".
- The photo taken while scanning stays first, and PSA's front and back photos are added after it (when PSA has them). Nothing is removed.

## Version 87: scanner tuned for the cert barcode only
- Card-name reading is off by default (names and photos come from "run PSA"), so the phone spends all its effort on the barcode. Turn it back on in scan options if you want.
- Two barcode readers work on different camera frames at once (phones with 4+ cores), and every other frame reads the middle of the box at full detail, so small or far-away barcodes read too.
- iPhone Pro: the scanner picks the camera that switches to the macro lens up close (Back Triple / Dual Wide Camera), like the Camera app. You can pick a different camera in scan options.
- Zoom buttons (1x 2x 3x) and a flashlight button show on the scan screen when the phone allows it. 2x is the default, so you can hold the slab a hand's length away where it stays in focus.
- The printed-number fallback is its own option ("If the barcode won't read, use the printed cert number"), on by default, and only kicks in after 3 seconds without a barcode.
- New scan screen look: corner-bracket viewfinder with a sweep line that turns green on a read, a clean top bar (settings button, owner and % shown under the title), messages at the top, zoom and flashlight just above the panel, a camera-style shutter, and each scan listed by cert number.

## Version 88: PSA photo first, full-screen photo viewer
- When a slab has PSA's photos, PSA's front is its main photo (then PSA's back, then your scan photo).
- Tap a photo in the Cards or Money list to open it full screen, then swipe left and right through that item's photos. Tap the X, the dark space around the photo, or press Esc to close.

## Version 89: older PSA labels scan
- Older PSA labels use a different barcode (Interleaved 2 of 5) than newer ones (Code 128). The scanner only looked for the newer kind, so older slabs never scanned. It now reads both (and Code 39). An older-style read only counts when it's a full 8 or 10 digits, and still has to match on two frames.
- The zoom buttons show the zoom the camera is really at.

## Version 90: who took the money
Run **upgrade-13.sql** once in Supabase (adds cards.paid_to).
- Marking anything sold now needs "Who took the money" (a card, Edit many, Scan to sell, a lot sale, the What sold CSV, the LastPack import, and trades where they added cash). It won't save until someone is picked.
- Sold cards show "Izea has it" / "Ozone has it". Sales from before this show "Who has the money?" until you pick.
- Summary > Partners: Paid back now includes sale money that partner took. Still owed = Spent - Paid back + Half of sold profit. If that comes out negative it shows "Owes the others".

## Version 91
- Removed the PSA button next to Scan in the card editor ("run PSA" fills names and photos now).

## v93
- Photos: swipe down to close the full-screen viewer. In card details, tapping a saved photo opens the swipeable viewer (with delete).
- Money: Buys and Payouts are separate tabs with counts and totals. Payouts have search and sort.
- LastPack import: "Who took the money" starts on Ozone (LastPack always pays Ozone).

## v94 (needs upgrade-14.sql)
- Sales make payouts: a sold card with "Who took the money" gets a payout (marked From sales). Sales on the same day, to the same partner and repacker share one payout ("LastPack | 60 slabs").
- Before making one, a payout in that week with the same photo as the card (or made for that card) is used instead, so nothing is counted twice.
- Sales with no pick whose photo matches a payout get linked to it, and the pick is filled from that payout.
- Unselling or changing a sale updates its payout. Deleting a From sales payout puts those sales back to "Who has the money?".
- RepackBridge.syncPayouts() runs it for every week.

## v95
- Sales make payouts only in the current week. Past weeks are left as they were.
- No auto payout is made when a hand-typed payout in that week already names the repacker for that partner (e.g. "LASTPACK SLABS" to Ozone). Link those by hand.

## v96
- Profit = sold money - spent money, split evenly, and a loss is split evenly too. Summary shows "- Half of the loss" when sales are under spend.

## v97 (needs upgrade-15.sql)
- Ozone is the bank. A payout to Ferex has "Paid out of Ozone's money" ticked by default, so it comes off Ozone's paid back automatically (and isn't counted twice in Paid out). Untick it for money Ferex got straight from a buyer. Existing payouts are left as they were.

## v98
- A loss is only split 50/50 once a week has nothing left to sell. While slabs are still unsold, a loss counts as $0 and the Summary says how many are left.

## Version 99: consigner portal and a new look
- New consigner portal at /partner/ for outside consigners (slabs only for now). Setup, deploy steps and a security test checklist are in **SETUP-PARTNERS.md**.
- After signing in, admins pick Repack Ledger or Consigner portal (tick "Always open my choice on this phone" to skip it). Profile > Consigner portal switches over any time. Consigner logins never see the ledger.
- Design pass: new type (Manrope), quieter colours, sentence-case labels, a foil edge on the week card, cleaner tabs, sheets and buttons. It all lives in theme.css and theme.js; nothing in the ledger's numbers changed.
- The pricer computer now also reads psacard.com cert pages and Card Ladder for slabs consigners scan. Update pricer.py there and restart it.

## Version 100
- Fix: on iPhone (home screen app), short pages in the consigner portal (Overview, Review, Intake & QC) left a gap under the bottom tab bar. Upload theme.css, sw.js and index.html.

## Version 101
- Consigner portal scanner: no moving line; zoom (1x 2x 3x, remembered) and flashlight buttons like the ledger's scanner, where the phone's camera allows them. The ledger's scanner drops the moving line too.
- Fix: scanning a cert with no PSA details yet said "malformed array literal". Already fixed in Supabase; consign.sql and consign-2.sql have the fix for new setups.

## Version 102
- One sign-in screen for everyone, titled Repack. Consigners land in their portal after signing in; admins get the area picker. Signing out of the consigner portal (or opening it signed out) goes to that same screen.
- The consigner portal's home screen app can open the shared sign-in screen without leaving the app.

## Version 103
- Consigners can submit a slab again once its earlier claim is finished (paid, denied or returned at QC). It stays blocked while an earlier claim for it is still open. Run consign-3.sql (already done in Supabase).
- Admin undo: every review, intake, QC and lock step shows an Undo button for a few seconds. Slabs at QC also have Not received, and the slab sheet has Not received yet, to move them back to Waiting to arrive.

## Version 104
- Undo approval: Intake & QC > Waiting to arrive has Undo approval for a whole claim and for each slab. It puts them back in Review. The slab sheet's button is called Undo approval too.

## Version 105
- Review claim: in Review, each claim has a Review claim button. Mark every slab Approve or Deny (each denied slab gets its own reason, with quick picks), see the approved total, and save the whole claim at once. Slabs that fail a rule start on Deny with the rule as the reason.

## Version 106
- Marking a slab received needs a scan: Scan to receive opens the camera and marks the slab received only when its cert matches (typing the cert is the fallback if the barcode won't read). Check claim does the same for a whole claim. Expected certs show only their last 3 digits until scanned.

## v107
- Profit = total sold - spent, always. Each partner gets half, and a loss is split 50/50 too, even while slabs are still unsold (the Summary says how many are left; the loss shrinks as they sell).

## v108
- Summary: removed the "x consignor %" line under Total market this week.

## v109
- Summary: "Market of what's left" under Total market, split into slabs and singles (unsold, not yet accepted by a repacker).

## Version 110
- Consigner portal (admin): Review, Intake & QC, Payouts and Review claim show each slab's PSA photo with its grade on it. Tap the photo to see it big (front and back).

## Version 111
- Consigner portal keeps a photo from the scan, like the ledger: when a cert reads, the app saves a photo of the slab with it (private storage, each consigner only sees their own). It's the slab's main photo for consigners and admins; PSA's front and back show next to it when PSA has them. Typed certs get an "Add a photo of the slab" button. Run consign-4.sql (already done in Supabase).

## v112 (needs consign-5.sql)
- Consigner portal: the last 5 Card Ladder sales (same grade) on the scan result and the slab sheet, with date, where it sold, sale type, price and a View sale link. The pricer saves them on each Card Ladder lookup.
- Consigner portal: pull any sheet down from the top to close it.
- Consigner portal: a slab with no PSA or Card Ladder data says "Waiting on PSA and Card Ladder" instead of promising an instant check.

## v113
- Consigner portal Review: search (slab name, cert, consigner, claim #), filter by consigner and by Ready to approve | Needs a price | Fails a rule, and minimize each claim (or all) to a one-line summary. Minimized claims stay minimized on that phone.

## v114
- Consigner portal slab sheet: Card Ladder green value shown next to Last 5 sales.

## v115
- Consigner portal fix: the Undo in the bottom message could still be tapped after it faded, so tapping a button in that spot (like "Mark received" in a pickup check) undid the last step. Undo now only works while it is showing.

## v116
- Scanners (ledger and consigner portal): a soft two-note chime with a little bubble pop for every slab scanned, and a low muted tap for a miss (sound.js, made in the browser, no audio files).

## v117 (needs consign-6.sql)
- Consigner portal chat: consigners get a Chat tab to message us. Every admin sees every conversation (chat button next to Ledger, with an unread count) and any of you can reply. New messages show up live, and push a notification to the other side: admins get "Message from Jay", the consigner gets "Mila replied". Tapping the notification opens that chat. Admins can also start a chat from a consigner's sheet (Message Jay) or New message.
- Consigner profile photos: Profile > Add a photo (cropped square). It shows in their header and next to their name for admins in Consigners, Chats and their sheet. Stored privately like scan photos.

## v118
- Consigner chat: a little more space under the message box so it no longer sits right on the tab bar.
## v119
- A slab still in stock in any week (not sold, not carried on, not accepted by a repacker) can no longer be added to another week. Blocked in the scanner, Add card, Bulk add, lots, trade-ins and offline uploads.

## v120
- New "Send to LastPack" choice on the start screen (next to Repack Ledger and Consigner portal): scan slabs going to LastPack, ours from any week (still in stock) and consigners' slabs from the consigner portal. The list stays on the phone until cleared; CSV exports the certs, one per line.

## v121
- Menu button in the header of both the ledger and the consigner portal (it replaces the portal's Ledger button). It opens the start screen: Repack Ledger, Consigner portal or Send to LastPack, even if this phone remembers a choice.

## v122
- CSV exports on iPhone no longer save an extra text file with the file name in it (the share sheet was given a title, which Save to Files kept as its own file).
- Send to LastPack: CSV now comes with lastpack-invoice-<date>.txt listing every slab (name, cert, ours or which consigner, market, 92%), with total market and the sale at 92%, split by ours and each consigner.

## consign-7.sql (database only)
- Recording a repacker sale for a slab whose payout was already locked now sends the consigner a "Sold" notification (once, not again on a re-import).

## v123
- Scanner reads tilted slabs: the barcode no longer has to be level. Before, a PSA barcode tilted more than about 10 degrees could not be read (it is wide and short, so no straight line crosses every bar). Now the reader finds barcode-shaped patches at any angle, turns each one upright and reads it, with the same glare handling as before. Works in the ledger scanner, the consigner portal scanner and photo reads.
- Tested on 168 synthetic slab frames (tilted 0-180 degrees, blur, glare, motion): 21% read before, 95% live and 98% from a photo now. On 18 of our own saved scan photos, turned to 20-135 degrees: 0-1 of 18 read before, 7-9 of 18 now (11 of 18 read when straight), no wrong reads.

## v124
- Ledger card sheets (edit and view) show the last 5 Card Ladder sales for a slab, like the consigner portal: price, date, where it sold, sale type, title and a View sale link. Needs upgrade-16.sql (adds cards.cl_recent). "Run CL" fills it; RepackBridge.setValues accepts a recent list per cert.

## v125
- Fix overpaid: when a partner was paid more than a week owes them, the Summary partner card (and the earlier-weeks list in Money) shows "Fix overpaid". Put the extra toward a week that still owes them (adds a minus payout here and a matching payout there), or record the money coming back (a minus payout, back to Ozone if Ozone is the bank).

## v126
- Shelved the last 5 sales on ledger card sheets (SHOW_RECENT=false). The saved sales stay in cards.cl_recent; flip the flag to bring them back.

## v127
- Consigner portal: slabs show PSA's photo first everywhere (list thumbnails, slab sheet, photo viewer, scan result). The photo taken while scanning is kept and shows after PSA's photos, or on its own when PSA has none.

## v128
- Consigner portal slab sheet: Prev and Next buttons (and the arrow keys) step through the slabs in the list you opened it from, with "3 of 12".
- Duplicate check for admins: a slab shows a Duplicate flag (row flag, list pill and a box on the slab sheet) when the same cert is in another open claim or still in the ledger's unsold stock. Earlier paid claims with the same cert show as "Consigned before".
- Tap the cert number on a slab sheet or an admin row to copy it.

## v129
- Consigner portal photo viewer: opened from a list, it has Prev and Next (and the arrow keys) to step to the next slab's photos without closing, with "3 of 12". Steps through the slabs in that list that have a photo.

## v130
- Consigner portal: the photo viewer opened from a slab sheet also has Prev and Next. Stepping moves the slab sheet underneath along with it, so closing the photos lands on the slab you stopped on.

## v131
- Removed the Scan to sell button from the ledger's quick actions. Selling a slab is still done from its card sheet.

## v132
- Photo grid view. Ledger Cards tab: a grid/list button next to the sort menu. Consigner portal: a grid/list button in the header. Each device remembers its choice.
- Tiles show the slab photo (PSA's first), the grade, the name and the value. Sold slabs are dimmed, flagged ones get a red edge, repack status and owner badges stay. Lots and "Added together" boxes keep their header with tiles under it. Tap a tile to open it; in Edit many a tap selects it. Review and QC tiles keep their Approve / Deny / Pass buttons.

## v133
- The photo grid is now the only view: the ledger Cards tab and the consigner portal always show slabs as photo tiles. The grid/list buttons are gone.

## v134
- Ledger photo tiles: the photo count badge is a small pill in the top corner again (it was stretching down the whole photo).

## v135
- Ledger card sheet: the Description box wraps long names onto as many lines as they need instead of one scrolling line. Enter still doesn't add a line break.

## v136
- Consigner portal Overview (admin): the Consigners list has a search box (name, email, phone, payout method) and a sort: Active this week (default, biggest buyouts first), Name A-Z, Paid most, or Turned off last.

## v137 (run consign-8.sql)
- Fix: "Turn login back on" now works. Turning a login off was blocking the sign-in but the profile kept saying Active, so the switch never offered to turn it back on. The portal now updates the profile itself, and consign-8.sql lets the consign-admin function's changes stick too.
- Archive a consigner: from their sheet, Archive consigner (only when they have no open slabs). Their login turns off and they leave the Overview list; claims, payouts and chats are kept, and exports still include them. "Archived consigners (n)" under the list opens a searchable archive, where Restore puts them back (and can turn their login back on).

## v138
- Tapping a notification takes you to it: a chat message opens that conversation (admins land in the consigner's thread), a new claim opens Review, approved / denied / QC / sold updates open My cards, a payout opens Home. If the app is already open it switches there; if the ledger is open it jumps to the consigner portal.
- Chat: tapping the message box keeps the newest messages in view. With the keyboard up the box sits right on top of it and the page scrolls to the latest message.

## v139
- Consigner portal: Consigners is its own admin tab, not tied to a week. Each consigner shows their latest claim date, number of claims, open slabs, anything locked but not paid, when they joined and what they've been paid all time. Search, plus sort by latest claim (default), most open slabs, name, paid most, newest consigner or turned off last. Archived consigners stay at the bottom.
- A consigner's sheet now has their full history with dates: consigner since, last claim, last payout, every claim (sent date and time, ship or drop-off, slab statuses, value; tap one to see and step through its slabs) and every payout (date, method, who paid).
- Overview stays weekly and shows just the consigners with slabs that week, with a link to the full list.

## v140 (run consign-9.sql)
- The consigner portal no longer works by week. The ledger keeps its weekly buys and sells.
- Admin Overview: all-time numbers with a range (All time, This month, Last 30 days, This year, by when claims were sent): market value consigners gave us (slabs that passed QC only), paid to consigners, our profit and margin (what repackers paid us minus the consigner's payout), owed but not paid, expected profit on slabs not sold yet (at the usual repacker %), and what's still in review / QC. Then each consigner's market, paid and profit, and the latest claims.
- Consigners tab and each consigner's sheet show the same lifetime numbers. Their history is one row per claim: date, slabs, market, paid, owed and status (In review, At QC, Waiting on sale, Owed, Partly paid, Paid), plus our profit for admins. Tap a claim to see every slab: its market, what the consigner gets, and for admins what the repacker paid and the profit.
- Payouts are made per claim: the Payouts tab groups by claim, and consign-9.sql links every payout to its claim (older ones too, where all their slabs came from one claim).
- Consigners see their own version without our profit: market value they gave us, paid to them, owed, waiting on sale, in review, and their claims with the same detail. My cards groups by claim.

## v141 (run consign-10.sql)
- Announcements: admins post "Looking for" or "News" items with an end date (or none) from Settings > Announcements, or the bar at the top of Overview. Consigners see the running ones at the top of their Home; they disappear on their end date. Posting can also send a notification to every consigner's phone. Edit, end now or delete any time.
- Pay rates per consigner: a consigner's sheet > Pay rates sets their own % per category (blank = the normal rate). It applies to slabs they add from then on, including the estimate they see while scanning, and their Home shows their own rates. Consigners with their own rate get an "Own rate" pill on the Consigners tab. Overall rates are still changed in Settings > What we buy.

## v142 (run consign-11.sql)
- Claims browser: Consigners tab > Claims lists every claim newest first. Search by claim #, consigner, cert or card name; filter Open, Owed, Paid, All or Archived; 30 at a time with Show more. Overview's Latest claims links to it.
- A claim's sheet has Prev / Next (and the arrow keys) to step through the claims in the list you opened it from.
- Admins can archive a claim once it has no open slabs (it leaves the Claims list; money records stay; Restore puts it back) or delete it (type DELETE to confirm). Deleting is only allowed when none of its slabs are sold, locked or paid.

## v143
- Fix: rows on the Claims list open their claim.

## v144
- Consigner portal: an admin-set estimate now sticks. The source is saved as "Set by <name> | <source>", so the database no longer treats it as an automatic Card Ladder or TCGplayer price and overwrites it on save.

## v145
- Ledger: no "half of the loss" while a week still has slabs to sell. Unsold cost is not a loss yet, so each partner's "still owed" is just what they spent minus what they've been paid back. A loss only splits 50/50 once every slab in the week has sold. Profit still splits 50/50 as before.

## v146
- Consigner portal: approving, denying, receiving or passing many slabs at once now saves them in one update, so the consigner gets one notification for the batch ("12 cards approved") instead of a string of single ones.

## v147
- Consigner portal, Intake & QC: each claim in "Waiting to arrive" and "At QC" can be minimized to its header (the arrow on the left), plus "Minimize all" per section. Remembered on the device, like Review.
- Chat now looks like iMessage: blue bubbles for you, gray for them, grouped runs with tails, time headers after an hour's gap, swipe left to see each message's time, "Delivered" under your last message, send arrow inside the box. Swipe down on the messages (or the box), tap the messages, or scroll up to close the keyboard.
- Payouts: "Recent payouts" rows no longer turn into a huge green tile in photo-grid mode, and each has a Statement button.
- Payout statements: consigners get a "Your payouts" list on Home. Tapping one (or a payout inside a claim) shows the statement: each slab's card, cert, grade, the market value we took it at and what they get after their percentage, plus the total and the amount paid, with PDF and CSV downloads. On a phone it opens the share sheet so they can save it to Files. Links with ?pay=<payout id> open a statement directly.
