// Supabase Edge Function: razorpay-webhook
// ---------------------------------------------------------------------------
// Receives Razorpay webhooks and records each captured payment for the ops
// console, which matches it to an invoice and updates the booking by itself.
//
// URL to paste in Razorpay → Settings → Webhooks:
//   https://<project>.supabase.co/functions/v1/razorpay-webhook?t=<workspace token>
//   (the token is the company's lead-capture token shown in Settings → Lead capture;
//    it only identifies the workspace — the webhook secret does the authentication)
// Events to tick: payment.captured, payment_link.paid (optional: order.paid, qr_code.credited)
// GET <url>  → health check used by Settings → Online payments → Check connection
//
// Env:   RAZORPAY_WEBHOOK_SECRET   the secret typed into the Razorpay webhook form
//        (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY are injected by the runtime)
// Deploy: supabase functions deploy razorpay-webhook --no-verify-jwt
// Setup guide: docs/PAYMENTS.md
// ---------------------------------------------------------------------------
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const SECRET = (Deno.env.get("RAZORPAY_WEBHOOK_SECRET") ?? "").trim();

const CORS = { "access-control-allow-origin": "*", "access-control-allow-methods": "GET, POST, OPTIONS", "access-control-allow-headers": "content-type, x-razorpay-signature" };
const J = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...CORS } });

async function hmacHex(secret: string, body: string): Promise<string> {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body));
  return Array.from(new Uint8Array(sig)).map((b) => b.toString(16).padStart(2, "0")).join("");
}
function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
  const url = new URL(req.url);
  const token = (url.searchParams.get("t") ?? "").trim();

  // GET = health check for the console's "Check connection" button (no secrets revealed)
  if (req.method === "GET") {
    const sb0 = createClient(SUPABASE_URL, SERVICE_KEY);
    const src0 = await sb0.rpc("resolve_lead_source", { p_token: token });
    const ws0 = src0.data?.workspace as string | undefined;
    let table = false;
    try { const t = await sb0.from("payments").select("id", { count: "exact", head: true }).limit(1); table = !t.error; } catch { table = false; }
    return J({ ok: true, deployed: true, secret: !!SECRET, workspace: !!ws0, table });
  }
  if (req.method !== "POST") return J({ ok: false, error: "POST only" }, 405);
  if (!SECRET) return J({ ok: false, error: "RAZORPAY_WEBHOOK_SECRET not set" }, 500);

  const raw = await req.text();

  // 1. authenticate: the body must be signed with our webhook secret
  const given = (req.headers.get("x-razorpay-signature") ?? "").trim();
  const expected = await hmacHex(SECRET, raw);
  if (!given || !safeEqual(given, expected)) return J({ ok: false, error: "bad signature" }, 401);

  // 2. which company: the workspace token in the URL
  const sb = createClient(SUPABASE_URL, SERVICE_KEY);
  const src = await sb.rpc("resolve_lead_source", { p_token: token });
  const workspace = src.data?.workspace as string | undefined;
  if (!workspace) return J({ ok: false, error: "unknown workspace token" }, 403);

  // 3. the payment entity
  let ev: any;
  try { ev = JSON.parse(raw); } catch { return J({ ok: false, error: "bad json" }, 400); }
  const event = String(ev?.event ?? "");
  const pay = ev?.payload?.payment?.entity ?? ev?.payload?.payment_link?.entity ?? null;
  if (!pay || !["payment.captured", "payment_link.paid", "order.paid", "qr_code.credited"].includes(event)) {
    return J({ ok: true, ignored: event || "no payment entity" });
  }
  const providerId = String(pay.id ?? "");
  if (!providerId) return J({ ok: true, ignored: "no payment id" });
  const notes = (pay.notes && typeof pay.notes === "object") ? pay.notes : {};
  const reference = [notes.invoice, notes.reference, notes.ref, notes.comment, pay.description]
    .map((x) => (x == null ? "" : String(x).trim())).filter(Boolean).join(" · ");

  const row = {
    workspace,
    provider: "razorpay",
    provider_id: providerId,
    event,
    amount: Math.round((Number(pay.amount ?? pay.amount_paid ?? 0) / 100) * 100) / 100, // paise → rupees
    currency: String(pay.currency ?? "INR"),
    email: pay.email ? String(pay.email).toLowerCase() : (pay.customer?.email ?? null),
    phone: pay.contact ? String(pay.contact) : (pay.customer?.contact ?? null),
    reference: reference || null,
    payload: ev,
  };
  // one row per Razorpay payment id — a retried webhook is a no-op
  const ins = await sb.from("payments").upsert(row, { onConflict: "provider_id", ignoreDuplicates: true });
  if (ins.error) return J({ ok: false, error: ins.error.message }, 500);
  return J({ ok: true, workspace, provider_id: providerId, amount: row.amount });
});
