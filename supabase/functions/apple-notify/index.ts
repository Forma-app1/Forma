// FORMA: إشعارات أبل (App Store Server Notifications V2).
// الرابط في App Store Connect ← App Information ← App Store Server Notifications (Production و Sandbox):
//   https://ywqguielxzzpqubgneoa.supabase.co/functions/v1/apple-notify
// ينشر بدون JWT (أبل ما ترسل توكن).
//
// الأمان: ما نعتمد على محتوى الإشعار. ناخذ منه رقم العملية بس، ونسأل أبل مباشرة (syncCustomer)
// ونكتب اللي تقوله. فلو أحد زوّر إشعار، أقصى شي يصير مزامنة لبيانات صحيحة من أبل.
//
// طلبات إدارية (لجواد وفواز بتوكن حسابهم، ترجع نتيجة بس، ما تكتب إلا بيانات أبل):
//   {"backfill": true}  يزامن مشتريات أبل القديمة اللي ما عندها منتج أو سعر
//   {"ping": "Production" | "Sandbox"}  يطلب من أبل إشعار تجربة
import { apple, jwsBody, syncCustomer } from "../_shared/apple.ts";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const json = (b: unknown, s = 200) => Response.json(b, { status: s });
const ADMINS = ["mrjawad70@gmail.com", "iifawaz77@gmail.com", "iifawaz777@gmail.com"];

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ err: "method" }, 405);
  const body = await req.json().catch(() => ({}));

  // الطلبات الإدارية لجواد وفواز بس (توكن حسابهم من اللوحة)
  if (body && (body.backfill === true || body.ping)) {
    const u = await fetch(Deno.env.get("SUPABASE_URL") + "/auth/v1/user", {
      headers: { apikey: Deno.env.get("SUPABASE_ANON_KEY")!, Authorization: req.headers.get("authorization") || "" },
    });
    const me = u.ok ? await u.json() : {};
    const email = String(me.email || "").toLowerCase();
    // نفس قاعدة اللوحة: الإيميل لازم يكون مؤكد
    if (!ADMINS.includes(email) || !me.email_confirmed_at) return json({ err: "no" }, 403);
  }

  if (body && body.backfill === true) {
    const { data } = await db.from("licenses").select("hash").eq("source", "apple").is("product", null).limit(60);
    const done: unknown[] = [];
    for (const r of data || []) {
      const id = String(r.hash).split(":")[1] || "";
      if (!/^\d+$/.test(id)) continue;
      try { done.push(await syncCustomer(id, true)); } catch (e) { done.push({ id, err: (e as Error).message }); }
    }
    return json({ n: done.length, done });
  }

  if (body && (body.ping === "Production" || body.ping === "Sandbox")) {
    const r = await apple(body.ping, "/inApps/v1/notifications/test", { method: "POST" });
    return json({ status: r.status, body: await r.json().catch(() => null) });
  }

  if (!body || typeof body.signedPayload !== "string") return json({ err: "bad" }, 400);
  let p: any = {};
  try { p = jwsBody(body.signedPayload); } catch { return json({ err: "bad" }, 400); }
  const type = String(p.notificationType || "").slice(0, 40);
  const sub = String(p.subtype || "").slice(0, 40);
  const env = p.data && p.data.environment === "Sandbox" ? "Sandbox" : "Production";
  let tx: any = {};
  try { if (p.data && p.data.signedTransactionInfo) tx = jwsBody(p.data.signedTransactionInfo); } catch { /* */ }
  const txId = String(tx.transactionId || "").replace(/\D/g, "");

  // سجل الإشعار (للتتبع بس، الأرقام في اللوحة تجي من بيانات أبل). نسجله بعد ما أبل تأكد العملية.
  const note = () => db.from("iap_notes").insert({ type, subtype: sub || null, env, tx: txId || null, orig: tx.originalTransactionId ? String(tx.originalTransactionId) : null });

  if (type === "TEST") {
    // إشعار التجربة يوصل بدون رقم عملية نتأكد منه، فنسجل واحد كل 10 دقايق بالكثير عشان ما أحد يعبي الجدول
    const since = new Date(Date.now() - 600e3).toISOString();
    const { count } = await db.from("iap_notes").select("id", { count: "exact", head: true }).eq("type", "TEST").gte("at", since);
    if (!count) await note();
    return json({ ok: true });
  }
  if (!txId) return json({ ok: true });
  try {
    const r = await syncCustomer(txId);
    if ((r as any).ok) await note();
    return json(r);
  } catch (e) {
    console.error("apple-notify", type, (e as Error).message);
    return json({ err: "sync" }, 500); // أبل تعيد المحاولة
  }
});
