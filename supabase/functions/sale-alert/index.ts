// FORMA: إشعار الشراء لجوالات جواد وفواز (صفحة admin).
// يصحيه التريقر sale_alert على licenses. ينشر بدون JWT: أي نداء يرسل بس الصفوف اللي ما انرسلت في sale_alerts.
// مفاتيح VAPID نفس push-tick (جدول push_keys)، وتنولد هنا لو ما كانت موجودة.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const ADMIN = "https://forma-app1.github.io/Forma/admin/";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown) => Response.json(b, { headers: cors });

async function keys() {
  const { data } = await db.from("push_keys").select("pub,priv").eq("id", 1).maybeSingle();
  if (data) return data;
  const k = webpush.generateVAPIDKeys();
  await db.from("push_keys").insert({ id: 1, pub: k.publicKey, priv: k.privateKey });
  return (await db.from("push_keys").select("pub,priv").eq("id", 1).single()).data!;
}

const LABEL: Record<string, string> = {
  founder: "عضوية مؤسس",
  plus: "اشتراك بلس جديد",
  renew: "تجديد بلس",
  manual: "عضوية مؤسس يدوية",
  basic: "تفعيل كود",
  trial: "بدأ تجربة بلس المجانية",
  convert: "التجربة تحولت لاشتراك مدفوع",
  cancel: "قفل التجديد التلقائي لبلس",
  refund: "أبل رجّعت المبلغ",
};
const TITLE: Record<string, string> = {
  founder: "شراء جديد 🎉", plus: "شراء جديد 🎉", manual: "شراء جديد 🎉", convert: "اشتراك جديد 🎉",
  renew: "تجديد اشتراك 🔁", trial: "تجربة جديدة", basic: "تفعيل جديد", cancel: "إلغاء تجديد", refund: "استرجاع مبلغ",
};
const from = (src: string | null) => (src === "apple" ? "من أبل" : src === "zid" ? "من زد" : src ? "من " + src : "");

async function push(sub: any, payload: string) {
  try {
    await webpush.sendNotification({ endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } }, payload, { TTL: 24 * 3600, urgency: "high" });
    return true;
  } catch (e: any) {
    const code = e && e.statusCode;
    if (code === 404 || code === 410) await db.from("admin_push").delete().eq("endpoint", sub.endpoint);
    else console.log("push fail", code);
    return false;
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const k = await keys();
  webpush.setVapidDetails("mailto:formafitsa@gmail.com", k.pub, k.priv);
  const body = await req.json().catch(() => ({}));

  // المفتاح العام: صفحة admin تحتاجه عشان تشترك
  if (body && body.pub) return json({ pub: k.pub });

  // تجربة: إشعار واحد لجوال مشترك، مرة كل دقيقة بالكثير
  if (body && typeof body.test === "string") {
    const { data: s } = await db.from("admin_push").select("*").eq("endpoint", body.test).maybeSingle();
    if (!s) return json({ err: "nosub" });
    if (Date.now() - Number(s.last_test || 0) < 60e3) return json({ err: "wait" });
    await db.from("admin_push").update({ last_test: Date.now() }).eq("endpoint", s.endpoint);
    const ok = await push(s, JSON.stringify({ title: "لوحة فورما", body: "تنبيه الشراء شغال. أول ما أحد يشتري يوصلك إشعار.", url: ADMIN, tag: "forma-sale-test" }));
    return json(ok ? { ok: true } : { err: "send" });
  }

  // الصفوف الجديدة (نعلّمها مرسلة قبل الإرسال عشان ما تتكرر لو انصحت الدالة مرتين)
  const since = new Date(Date.now() - 3600e3).toISOString();
  const { data: rows } = await db.from("sale_alerts").update({ sent_at: new Date().toISOString() })
    .is("sent_at", null).gte("created_at", since).select("*");
  if (!rows || !rows.length) return json({ sent: 0 });
  rows.sort((a: any, b: any) => a.id - b.id);

  // عدد مشتريات اليوم بتوقيت الرياض
  const r = new Date(Date.now() + 3 * 3600e3);
  const dayStart = new Date(Date.UTC(r.getUTCFullYear(), r.getUTCMonth(), r.getUTCDate()) - 3 * 3600e3).toISOString();
  const { count } = await db.from("sale_alerts").select("id", { count: "exact", head: true })
    .gte("created_at", dayStart).in("kind", ["founder", "plus", "renew", "manual", "convert"]);
  const today = count ? ` · رقم ${count} اليوم` : "";

  const msgs = rows.length > 3
    ? [{ title: `${rows.length} تحديثات جديدة`, body: rows.map((x: any) => LABEL[x.kind] || x.kind).join("، "), tag: "forma-sale-many" }]
    : rows.map((x: any) => ({
        title: TITLE[x.kind] || "لوحة فورما",
        body: [LABEL[x.kind] || x.kind, from(x.source)].filter(Boolean).join(" ") + (["cancel", "refund", "trial"].includes(x.kind) ? "" : today),
        tag: "forma-sale-" + x.id,
      }));

  const { data: subs } = await db.from("admin_push").select("*");
  let sent = 0;
  for (const s of subs || []) {
    for (const m of msgs) if (await push(s, JSON.stringify({ ...m, url: ADMIN }))) sent++;
  }
  return json({ alerts: rows.length, sent });
});
