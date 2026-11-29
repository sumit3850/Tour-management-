/* Service worker — makes the driver & guide ops apps work offline.

   Strategy:
   - App shell (the HTML pages, the Supabase JS bundle, the logo/icons) is
     precached on install and served cache-first, so the pages OPEN with no
     internet.
   - Navigations are network-first (falling back to cache) so that when the
     device IS online it always gets the freshly-deployed build, and only
     falls back to the cached copy when offline.
   - Supabase API calls (…supabase.co…) are never touched — they go straight
     to the network. The apps queue their writes in localStorage and flush
     them when the connection returns, so a failed API call offline is
     expected and handled by the app, not the cache. */
var CACHE = "ie-ops-v224"; /* v224: one-press Invoice chip on every tour card (form filled from the tour, invoice generated at once); invoice series protection — only the latest invoice can be deleted (its number is reused), earlier ones are cancelled instead and stay in the folder stamped CANCELLED with their number retained; Status column in the invoices sheet. */ /* v223: invoice header puts Place of supply and the client GST No. under the address, with Invoice #, Date of invoice and Client type on the right; the tour summary box is gone — the group invoice opens with one package line (nights · tour name · code, tour dates and party size under it) instead of five category lines; HSN/SAC column; Total GST row; a typed-over sub-total recalculates CGST / UTGST in text-edit mode; pay-online amount labelled Advance payable now on a proforma and Balance payable on the tax invoice. */ /* v222: invoice layout — numbered lines with a SAC code each (five tourism SAC codes, chosen per line), Qty / Rate / Amount, CGST + UTGST (or IGST) with the percentage of each set per invoice, a per-SAC tax summary with the tax in words, Place of supply in the header, and a choice of which bank details print (Indian account, international account or both) made in the form and changeable on the document. */ /* v221: saved cost based analyses, quotation folder and saved invoices redrawn as compact folder rows — document number in mono, title, who / type / date underneath, status chip or Profit / Loss / Proforma / Tax invoice tag with the amount on the right, open / edit / delete as icon buttons; quotation folder opens with Conversion / Sent / Accepted / Lost tiles. */ /* v220: editorial skin across the console — grid-paper canvas, hairline cards, outlined state chips and uppercase column labels; Money due and Departures rebuilt as notification-style rows (name — state sentence, amount, tag and date on the right, quick actions); bookings messaging tools fold into one "Message guests" panel so the list leads; tour column wider on desktop. */ /* v219: Reminders — in-app notification centre (header bell + sidebar entry + dashboard card): payment reminders N days before due and overdue alerts, GSTR-1 / GSTR-3B / GST payment dates, departures in the week ahead, scheduling gaps and review requests, with Unread / All / Overdue / category tabs, mark read / done, and an emailed or copied daily digest; bookings list shows "in N days" / "overdue by N days" under the due date; review request rewritten (first name, "ji" for Indian guests, party members named, session wording) with an editable preview before sending. */ /* v218: the session-vs-group analytics card counts only completed tours that have a saved cost based analysis (others are listed as waiting), with its own filter — Both / Sessions / Group tours, year, month, from–to dates — and a per-tour table in single-type view; phone layout no longer widens the page. */ /* v217: session tours never borrow a group rate card as an expense estimate; the session-vs-group card shows clients, seats, bookings, per-client cost, how many tours carry real cost data, and profit on the costed tours only. */ /* v216: analytics "Session tours vs group tours" card — two pies side by side, each with total tour cost, expenses and profit (ring = expenses vs profit, loss shown in red). */ /* v215: the dashboard Operations Board lists every unfinished operation (it used to stop at four) and the Departures card every unfinished tour (it stopped at eight), so a session scheduled after the next few tours is no longer hidden. */ /* v214: Tours → Restore from link rebuilds a missing tour from its registration link (same ID, dates, category); the per-record sync guard now survives a reload so a stale copy from another device can never drop a tour. */ /* v213: dashboard Departures lists every unfinished tour — a session whose first date has passed stays listed by its next date, a group tour on the road shows its end date. */ /* v212: session tours stay on the Tours board until their last date has passed — an operation marked Completed after an earlier session date no longer hides them, and the Upcoming tab now includes tours that are ongoing today. */ /* v211: analytics counts clients as unique people (matched by phone, email and name against the customer database, never more than the seats booked) and normalises countries (Indian, British, UK → one market). */ /* v210: inbox date lists DD-MM-YYYY; analytics big pies with shares on the slices (cost breakdown, guests & markets with an Indian clients tile) plus collections by month, margin by category, quotation win rate, revenue per guide and guests by year; cost based analysis opens the saved analysis read-only with Edit, tour picker inside the panel; sidebar order Tours / Tour costing / Logistics / Bookings, Reservations removed. */ /* v209: Calendar → Share gives a read-only live calendar link (calendar.html, token kept in prefs, get_public_calendar RPC); Make a new link revokes the old one. */ /* v208: build number beside the logo; dashboard Departures card (next 7 days + every upcoming departure with seats, guide, contact and fill warning) next to Money due, occupancy chart removed; inbox dates DD-MM-YYYY; cost sheet categories under Categories; tour-costing tabs Cost sheet / Quotations / Invoices / Cost based analysis / Billing; bookings page redesigned with filters, search and soft buttons; analytics: guests by month, cost breakdown donut, profit for completed tours only, receivables ageing removed, Excel export. */ /* v207: every amount and column heading on quotations, invoices and page 2 is left-aligned, as is the quotation price table in the console; applies to saved documents too. */ /* v206: quotation and invoice forms as three simple steps — Tour ID & name from the Tours list, guest from the customer database (name, address and client type filled in), prices; Tour ID printed under the document number; quotation page 2 (payment information) shown under page 1 in the preview and on saved quotations. */ /* v205: invoices print Includes above Payment details; bank accounts one under the other with room to breathe; large UPI QR in a pay-online panel with the amount, UPI ID, pay button and payment reference, on invoices and quotation page 2. */ /* v204: invoice line items in Description / Qty / Rate / Total columns; the platform fee is carried inside the guide charge instead of its own row; GSTIN printed under the CIN on every document. */ /* v203: Billing & instructions rebuilt (tax & charges, pay online with UPI QR upload, bank accounts side by side, policies); platform fee 3% Indian / 1.18% foreign and GST on quotations and invoices; invoices print bank details, QR, GSTIN, deposit / pending and the amount in words. */ /* v202: faster sign-in — screen paints as soon as the workspace data lands, no re-upload of an unchanged workspace, inbox rows (with attachments) downloaded only when new or changed; load trace under Settings → Sync status. */ /* v201: dashboard analytics summary sits above Today and next 7 days; phone KPI tiles put the number beside the icon with the title under them, words never split. */ /* v200: dashboard Analytics summary card — total tour cost with received / pending split, expense, profit, seats sold, lead conversion and a 12-month revenue / profit sparkline; replaces the Payments card. */ /* v199: analytics re-renders when a sync brings newer data while open; live stamp under the title. */ /* v198: revenue overview panel in neutral grey instead of blue. */ /* v197: analytics opens on All time; Revenue overview card — total tour cost, advance received, pending, total tour expense and tour profit with received / pending and expense / profit split bars. */ /* v196: analytics rebuilt — one date-range filter, eight cards (money by month, profit by tour, receivables ageing, seat occupancy heat-map, cost breakdown, team utilisation, sales funnel, guests and markets), SVG charts with tooltips and a table view each. */ /* v195: guide and driver apps on the Duralux skin; phone KPI tiles sized to the screen; profit strip labels wrap. */ /* v194: registration forms ask City and State after the residential address (tour and session); carried onto the booking and customer records, their edit dialogs, the bookings table and the sheet columns. Sign-in loads all per-record tables in parallel and paints as soon as the data lands. */ /* v193: console restyled to the Duralux admin design system — Inter, #3454d1 primary on a #f0f2f8 canvas, white sidebar and header with inline search, 8px hairline cards, small-caps buttons, soft-tint badges; matching dark skin. */ /* v192: guide app operation card as an ops sheet — countdown ring, fee / nights / pax strip, Team / Transport / Stays / My dates / Notes tabs, segmented status bar; compact spacing. */ /* v191: guide app card — guides listed by role (Lead guide / Assistant guide, "(you)"), tidier header, fee strip, uniform buttons. */ /* v190: a guide phone / code edit is pushed to the cloud at once and confirmed, so the new code works in the guide app immediately. */ /* v189: driver app shows one card per operation with every leg listed inside (no duplicate cards for several date ranges). */ /* v188: messaging gateway (WhatsApp Business API, SMS, email via the notify edge function), automatic tour-updated notices. */ /* v187: Notify team — professional message with guide and driver console links; WhatsApp all / SMS all / Email all. */ /* v186: Notify team on every operation — WhatsApp / SMS / email to each guide and driver with a Sent mark. */ /* v185: saved invoices never show edit boxes, delete crosses or Add line item — stored documents are finalized on open, on save and at boot. */ /* v184: invoice stage — Proforma (advance request) or Tax invoice, same number; stamp, settlement wording and pay-now amount follow it. */ /* v183: invoices open as the finished document; edit mode is left automatically before save / print / email. */ /* v182: a tour that has not started yet is never listed as completed, whatever its operation status says. */ /* v181: tours and operations move to Ongoing / Completed automatically by date or operation status; both boards open on Upcoming. */ /* v180: sub-section tab rows never push the page wider (scroll unless they fit); cost calculator panel is a white card. */ /* v179: all buttons blue; bank accounts as one dropdown with a default checkbox; saved profit rows tidy on phones; long button labels wrap. */ /* v178: analytics redesign — SVG charts (animated bars, line, donuts, tooltips), even filter rows on phones; folder actions on one line; accepted-quotation rows; Nights; more texts removed. */ /* v177: more instruction texts removed; quotation page-2 payment details under Billing & instructions; Group Quotation renamed Quotations; profit figures fit on phones; day / night themes only. */ /* v176: uniform button groups everywhere — equal widths, two per row on phones. */ /* v175: profit calculator — compact stat strip, "label : amount +" expense lines with add-on costs, uniform buttons on phones. */ /* v174: instruction texts removed; sub-tab rows keep the chosen tab in view; calculator "+" adds to a line; dark-mode chips and op buttons readable; phone dropdown sheet; Billing & instructions under Tour costing; calendar redesign. */ /* v173: phone layout — tab rows scroll instead of widening the page, lighter headings and folder rows, invoice preview header no longer wraps the number. */ /* v172: guide payments log (console tab + guide app Payments tab); guide app banners removed; motion on touch. */ /* v171: console-wide motion — buttons spring / press, tab rows ripple, cards pop in and lift. */ /* v170: sidebar menu 3D wave-pop motion. */ /* v169: only a Lead guide sets the operation status; an assistant status is recorded against their name. */ /* v168: renaming a guide in the directory renames them on every tour, operation, allotment and reservation. */ /* v167: guide directory "Test app" backend check; apps tag submissions with the workspace the backend served; SQL fix for the frozen guide/driver login. */ /* v166: guide shadow operations are built on boot, on every cloud pull and before every push (not only after an edit); guide app shows the console build. */ /* v165: additional guides get their own operation copy in the guide app; phone cards use label : value rows everywhere. */ /* v164: operation session dates carry a per-guide allotment (role + amount per date); tour dialog session dates with pickup; bookings as label : value cards with actions on top. */ /* v163: guide contacts from the directory; console op card without amounts; guide app sign-in redesigned with motion + instant offline restore. */ /* v162: tour dialog guide blocks (guide, role, working dates, session type, auto fee, phone / email); guide app shows each guide their own dated plan + amount. */ /* v161: operations carry a tour type (group / session / mixed), guides with roles + fees, and per-date session rows shown in the guide app. */ /* v160: operation cards (console + guide app) show code / name / dates with aligned "label : value" rows and the guide fee; tours carry guide role + fee. */ /* v159: quotation / invoice figures edited as text recalculate (pending = total - deposit) and are saved to the record; existing documents repaired at boot. */ /* v158: invoices start with the five standard categories (blank), plus deposit / pending rows auto-filled from the quotation. */ /* v157: quotation / invoice dialogs fit a phone screen (header reflows, policy tables wrap); boot sync pulls before flushing; 7-day keep window for unpushed records */
var SHELL = [
  "config.js",
  "driver-app.html", "ops-guide.html", "register.html", "respond.html", "departures.html", "feedback.html", "index.html",
  "manifest.json", "driver-manifest.json", "guide-manifest.json",
  "assets/logo.png", "assets/logo.jpg", "assets/icon.svg", "assets/icon-192.png", "assets/icon-512.png", "assets/apple-touch-icon.png",
  "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"
];

self.addEventListener("install", function(e){
  e.waitUntil(
    caches.open(CACHE).then(function(c){
      /* allSettled + per-item catch: one asset failing to precache (e.g. a
         missing logo variant) must not abort the whole install. */
      return Promise.all(SHELL.map(function(u){ return c.add(u).catch(function(){}); }));
    }).then(function(){ return self.skipWaiting(); })
  );
});

self.addEventListener("activate", function(e){
  e.waitUntil(
    caches.keys().then(function(keys){
      /* Drop only OLD app-shell caches. Never touch "ie_dur" — that's the
         driver/guide offline session store, which must survive SW updates. */
      return Promise.all(keys.filter(function(k){ return k !== CACHE && k !== "ie_dur"; }).map(function(k){ return caches.delete(k); }));
    }).then(function(){ return self.clients.claim(); })
  );
});

self.addEventListener("fetch", function(e){
  var req = e.request;
  if (req.method !== "GET") return;                 /* never cache writes (Supabase inserts) */
  var url;
  try { url = new URL(req.url); } catch (err) { return; }
  if (url.hostname.indexOf("supabase.co") > -1) return;  /* API → straight to network */

  if (req.mode === "navigate" || req.destination === "document") {
    /* Network-first for pages: fresh when online, cached copy when offline. */
    e.respondWith(
      fetch(req).then(function(res){
        var copy = res.clone();
        caches.open(CACHE).then(function(c){ c.put(req, copy); });
        return res;
      }).catch(function(){
        return caches.match(req).then(function(m){ return m || caches.match("driver-app.html"); });
      })
    );
    return;
  }

  /* config.js (the tenant registry) is network-first like navigations, so a
     branding/tenant/key change reaches online clients immediately; it still
     falls back to the cached copy offline so the field apps keep working. */
  if (url.pathname.split("/").pop() === "config.js") {
    e.respondWith(
      fetch(req).then(function(res){
        var copy = res.clone();
        caches.open(CACHE).then(function(c){ c.put(req, copy); });
        return res;
      }).catch(function(){ return caches.match(req); })
    );
    return;
  }

  /* Everything else (JS bundle, images): cache-first, fall back to network. */
  e.respondWith(
    caches.match(req).then(function(m){
      return m || fetch(req).then(function(res){
        var copy = res.clone();
        caches.open(CACHE).then(function(c){ c.put(req, copy); });
        return res;
      }).catch(function(){ return m; });
    })
  );
});
