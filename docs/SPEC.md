# Almarwa Lite: spec v0.1

Decisions taken by reputable-POS practice (Ahmed: no design questions, keep it very simple).

## Standards (same as KAYAN)
- Stack: Flutter (Windows desktop + web) front end, NestJS + Prisma + PostgreSQL backend.
- Arabic UI (RTL). Every error says what happened and how to fix it.
- Speed: one process per core, short DB transactions, indexed barcode lookup.
- One Setup file. Every push runs CI (backend on real PostgreSQL, Flutter analyze/test).
- Accuracy: money stored as integer piasters (no floats); stock never negative; document numbers gapless.

## Users
- Two roles only: OWNER (everything) and CASHIER (sell, view stock, close own shift).
- 1 to 2 users per shop; no permission matrix. Licence: later (same activation idea as KAYAN, a single seat count).

## Screens (v1)
1. Cashier: scan/type barcode or search by name, cart with qty, line discount, invoice discount,
   payment cash/card/mixed, change due, print receipt, hold/resume a cart, return by receipt number.
2. Items: add/edit (name, barcode, unit, cost, price, min stock), quick add from cashier.
3. Stock: receive goods (purchase-in), adjust/count, write-off with reason, movement history, low-stock list.
4. Shift/cash: open shift with float, close with counted cash, difference shown.
5. Reports: daily sales, top items, stock value, profit estimate (price minus cost).
6. Settings: shop name, receipt footer, tax % (optional, default 0), backup now + auto weekly (keep last 3).

## Rules
- Sale rejected if qty exceeds stock (shows item and available qty, cart kept).
- Sale and stock movements commit in one transaction; returns add stock back.
- Cashier cannot change price above/below limits? No: only OWNER edits item prices; cashier may give discount up to owner-set max %.
- Cancelled sale = return of the whole receipt, never deletion.
- Backup: full DB dump, verified before old ones removed.

## Not in v1
Accounting, HR, purchases ledger, customers' credit, multi-branch, e-invoice. (Add per demand.)

## Delivered in batch 3
- Settings (shop name, receipt footer, max cashier discount), licence (15-day trial, then offline Ed25519 activation tied to the device, seats = users; expired = read-only), backup (JSON gz, weekly, verified, keeps last 3, restore with safety copy).
- Single install: Setup bundles the app + node + backend + a private PostgreSQL started by the backend (no separate DB install). Data in %ProgramData%\AlmarwaLite. Server starts at Windows login.
- Licence: ALM1 keys issued by the KAYAN generator with a separate home (see docs/LICENCE-AR.md). Public key goes in `distribution/public-key.pem` (installed as public-key.pem).
- Not yet: receipt printing (needs a bundled Arabic font), barcode label printing, multi-PC firewall guidance.

## Delivered in batch 4
- Receipt printing: 80mm roll PDF, Arabic RTL, bundled Noto Naskh Arabic + Noto Sans (SIL OFL, `app/assets/fonts/OFL.txt`); button on the receipt dialog opens the system print dialog.
- Barcode labels: 50x30mm, Code128, name + price; items without a barcode get a valid internal EAN-13 style code saved on the item.
- Checked visually from rendered PDFs. Not yet tested on a real Windows printer.

## Delivered in batch 5
- Categories (owner manages; filter in items screen; deleting a category keeps its items) and weight items: sold per kg, quantity entered in kg, stored as integer grams, line amount rounded like the server; stock, count, write-off, receipts, labels work in kg. Unit type cannot change after creation.
- Multi-PC: Setup task "install server on this PC" (default on); cashier PCs untick it and type the server address once (remembered). Firewall rule TCP 3100 on Private networks only, removed on uninstall. Steps in `docs/MULTI-PC.md` (Arabic).

## Batch 6: licence = KAYAN scheme, own prefix
- Key `ALM1.<payload>.<Ed25519 signature>` over the literal `ALM1.<payload>`; payload v=1, keyId (single use), type ACTIVATION|RENEWAL|SEATS|TRANSFER, licenseId, machineId (KM-XXXX-XXXX-XXXX-XXXX), issuedAt, term MONTHS|DAYS|PERPETUAL, seats INCREASE|CAP|PRESERVE, transfer state. Request code `ALMREQ1.<payload>.<check>`.
- KAYAN keys (KYN1/KYN2) are refused by format; ALM1 keys fail in KAYAN the same way. Separate keypair.
- Verify only; public key from `public-key.pem` in the install folder (tests may use a generated key). Private keys are refused if pasted.
- 15-day trial before the first key; expired = read-only; activation screen opens at start when expired, banner during trial.

## Batch 7: barcode + flagship cashier + coexistence with KAYAN
- Cashier redesign: barcode box on top (always focused; scanner digits + Enter adds at once; weight items ask kg; unknown code shows a fix-it message; focus returns after dialogs; stray scanner keys are captured back into the box), cart table (name, qty with +/-, price, line total, remove), big grand total, one green Pay button (F2), cash dialog with quick amounts (exact/50/100/200/500) and live change, F4 discount, F6 hold, F7 resume. Narrow windows scroll sideways instead of overflowing.
- Coexistence with KAYAN: own install dir `AlmarwaLite`, own AppId, own ProgramData folder, firewall rule "Almarwa Lite" (TCP 3100-3109, Private), bundled node renamed `almarwa-node.exe` so uninstall/upgrade only stops Almarwa's process (never `node.exe`). Embedded PostgreSQL uses 55432 or the next free port (never 5432). Backend uses 3100 or the next free up to 3109, saved to `server.port`; the app finds it by `/ping`. Explicit PORT / ALMARWA_PG_PORT that is busy gives an Arabic fix-it error. A second launch exits quietly ("already running"). CI guard: `installer/check-coexist.mjs`.
- Guides (Arabic, reconciled with the real app): `docs/guides/`.

## Batch 9: money-safety fixes (from Rafeeq's review, each verified in code and covered by tests)
- Returns: the sale stores the shift that paid the refund plus cash/card refund parts (cash = cash - change, card = card). Shift close expected = float + cash kept - cash refunds paid from this drawer. A return needs an open shift.
- Price change after scan: the cashier screen sends the price it showed; the server answers 409 PRICE_CHANGED with the new prices, saves nothing, the screen refreshes the cart.
- Retry safety: each cart has an idempotency key (changes when the cart changes); the server returns the already saved sale for the same key (also for simultaneous duplicates, unique key). Numbers stay gapless.
- Stocktake locks the item row (FOR UPDATE) so a sale committing meanwhile cannot make the counted difference stale.
- Shift close validates the counted amount (whole number of piasters, 0 or more); a bad value leaves the shift open with an Arabic fix-it message.

## Shop practice decisions (POS scenario review)
- Rounding: money is integer piasters; weight lines are rounded to the nearest piaster once per line; totals are sums of lines (no rounding drift).
- Held sale: saved on this PC (survives closing the app or a power cut). Stock is not reserved. On resume, prices are refreshed to the current price; the cashier sees the new total before paying.
- Zero-stock sale: refused with a message ("الكمية أكبر من الرصيد"). Stock never goes negative. Fix: receive stock first.
- Return: whole invoice, by invoice number only. No return without a receipt. Refund is counted on the shift that pays it (needs an open shift).
- Shift: expected = float + cash kept - cash refunds; card excluded; shortage/surplus shown at close.
- Low stock: stock <= the item's minimum (set per item); orange banner and "ناقص".
- Receipt: 80mm roll via the system print dialog; long names wrap/clip to one line.
- Restore: refused while a shift is open (close it first); a safety copy of current data is made before replacing.
- Power cut: a sale (lines, stock, counter) is one transaction, all or nothing. Held sales are kept; the cart being typed is lost.
- Not supported (by design): scale-embedded weight barcodes, connected scale, partial return, pay-outs from the drawer.

## Lite notes 1-16 (approved by the owner, replaces the earlier "by design" limits on returns/printing)
- Look: KAYAN colours (navy 203B60, primary 1D5CD6; dark mode amber/sky/green), IBM Plex Sans Arabic bundled, logo and emblem from KAYAN branding, installer and exe icon from the emblem. Text size steps 90-140% and light/dark live in the side rail and in Settings, kept on each PC.
- Roles: OWNER (everything), MANAGER (sell, returns without limit, items/prices, stock, reports, close any shift), CASHIER (sell, hold, own shift, returns within the limit). Enforced on the server (`auth/permissions.ts`); only the owner creates users (`/users`); the last active owner cannot be removed. First login of a new user forces a password change, except card cashiers.
- Cashier card: a Code128 code (6-32 of A-Za-z0-9._-, unique, not an item barcode). The owner generates one (shown once, printable) or links an existing printed card. Only a SHA-256 hash is stored. The login screen detects a reader (8+ keys, under 60 ms apart, then Enter) and calls `POST /auth/badge-login`; 5 wrong codes per address lock it for 60 s. Cashiers only; revocable.
- Server address: gear button on the login screen and Settings; default `http://localhost:3100` (or `server.port` on the server PC).
- Menu (no "Returns" item): البيع، الأصناف، المخزون، الوردية، التقارير، المستخدمون، الإعدادات by role. Returns are a side-panel button "مرتجع بالرقم" on the sale screen; "استدعاء معلّقة" resumes a held sale; "إعادة طباعة آخر فاتورة".
- Returns: partial or full, per line quantity (kg for weight items), reason, refund method (same as payment / cash / card), damaged (no stock back), numbered return documents (gapless), refund shares add up exactly to what was paid. A cashier is limited by `cashierReturnMaxPiasters` (default 500.00) and `returnWindowHours` (24); above that a manager or owner types name and password (403 NEEDS_APPROVAL). Return receipt printed; the screen "رجوع للبيع".
- Shift close: cashier close is blind (match / short / over); owner and manager see amounts and can close any open shift.
- Receipts: 80 or 58 mm, logo, address, phone, cashier, invoice barcode `S<number>`, reprint marked "نسخة". Silent printing to the chosen printer (auto-print option, copies) on each PC; otherwise the print dialog. Page height follows the content; the Windows driver handles cut and drawer. Raw ESC/POS is not built: add only if the shop printer needs it.
- Reports (owner/manager): from-to dates with presets (max 366 days): by day, by item, by cashier, shifts, returns, stock and low stock; export CSV (opens in Excel, Arabic safe) and print A4 with the logo.
- Activation tool: `tools/Almarwa-Key-Generator.cmd` (vendor only, needs Node 20+), guide `tools/ACTIVATION-TOOL-AR.md`. The product only holds the public key. Trial default is now 5 seats.

## Lite notes 17-18
- 17 Profile photo: every user sets their own picture from the round avatar in the side rail ("صورتي": choose / change / remove). Resized to 160 px PNG on the device, stored on the user (`User.photo`), endpoints GET/PUT/DELETE `/profile/photo`, never listed in `/users`. Shown with an amber ring in the rail.
- Discount cap (cashier): line discounts + invoice discount together must stay within the max % of the undiscounted total.
- 18 Product pictures: add / change / remove in the item dialog (owner and manager), resized to 160 px PNG, stored in a separate `ItemImage` table (included in backups). Lists carry only `imageV`; images are fetched lazily and cached in memory per version, so the items screen and cashier search stay fast. Thumbnails show in the items list and cashier search results.

## Lite notes 19, 20, 22
- 19 Backup: automatic copy once a day, last 7 automatic and last 7 manual kept; restore asks with the copy's date; corrupt file refused, data untouched.
- 20 Cashier never receives cost, profit or margin: a global response filter on the server removes those fields for the cashier role.
- 22 Expenses (owner and manager): ready types (إيجار، مرتبات، مياه، كهرباء، إنترنت، مواصلات، صيانة، أخرى) + own types; one form (type, amount, note, date, "paid from drawer"). Drawer expenses lower the shift's expected cash; others do not. Totals by type and by month on the screen; the daily report has expenses and profit after expenses. Drawer expense of a closed shift cannot be deleted. Included in backups.

## Lite note 21: selling units
- Piece items can have extra selling units with free-text names (carton, dozen, roll...): name, pieces inside (2+), price, optional own barcode. Stock stays in pieces. Items screen: "وحدات بيع تانية" in the item form.
- Cashier: scanning a carton barcode adds the carton line; tapping an item that has units asks once (piece or a unit). Lines of the same item in different units stay separate. Receipt, returns and held sales show "اسم (وحدة)".
- Sale line stores quantity and price in the selling unit plus the name and factor; stock moves quantity x factor (sale and return). Cost is per unit (cost x factor), so profit is right. Reports by item show pieces.
- Weight items cannot have extra units. Included in backups.

## Lite note 23: customer / supplier accounts (optional)
- Menu "العملاء والموردين" (owner and manager). One small form to add an account (name, phone, "ده مورّد"). Plain cash sales never need one.
- Customer: owner/manager can put the unpaid rest of a sale on a customer ("آجل") at the payment step. The statement shows bought (after returns), paid, remaining. "العميل دفع" records a payment (optionally into the drawer). A return of a credit sale first cancels the unpaid balance; only the rest goes back as money.
- Supplier: "بضاعة اتسلمت (آجل)" and "دفعنا للمورّد" (optionally from the drawer). Statement shows bought, paid, remaining.
- Drawer: only payments ticked "from/into drawer" change the shift's expected cash. Cashiers can list customer names only and cannot sell on credit. Included in backups.


## Jobs and permissions (note 24)
- Owner picks a job per user: كاشير، محاسب، مدير، أمين مخزن (or مالك). Each job comes with ready ticks: cashier = sell, return; accountant = reports, cost, close all shifts; manager = everything except owner-only; storekeeper = items, stock, cost.
- Owner can tick or untick afterwards (sell, return, unlimited return, unlimited discount, credit sale, see cost, items, stock, reports/expenses/accounts, close all shifts). Ticks equal to the job's set are not stored, so the job's set stays the default.
- Owner-only and not tickable: users and cards, settings, backup, licence, deleting items.
- The server decides everything from the effective ticks (guard sets `req.user.perms`): discount cap, credit sale, return limit and approval (the approver must hold unlimited return), blind shift close (no close-all tick), cost hiding (no cost tick). The app only hides what would be refused.
- Selling, opening a shift and returning now require their ticks on the server too.
