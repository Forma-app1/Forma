// FORMA: إشعار الشراء لجوالات جواد وفواز (صفحة admin).
// يصحيه التريقر sale_alert على licenses، و _watch_run (إنذار الخراب وتقييم المتجر). ينشر بدون JWT: أي نداء يرسل بس الصفوف اللي ما انرسلت في sale_alerts.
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

const PROD: Record<string, string> = {
  "sa.forma.app.founder": "عضوية مؤسس", "sa.forma.app.plus.weekly": "بلس أسبوعي", "sa.forma.app.plus.monthly": "بلس شهري", "sa.forma.app.plus.yearly": "بلس سنوي",
  "sa.forma.app.plus.monthly.founder": "بلس شهري (مؤسس)", "sa.forma.app.plus.yearly.founder": "بلس سنوي (مؤسس)",
};
const SALE = ["founder", "plus", "renew", "convert"];
// بيعة، بيعتين، 3 بيعات، 11 بيعة
const cnt = (n: number, one: string, two: string, few: string) => (n === 1 ? one : n === 2 ? two : `${n} ${n <= 10 ? few : one}`);

// العنوان يفرق من أول كلمة: «💰 بيعة» دفع، و«تجربة مجانية» ما دفع شي
function message(kind: string, l: any, today: number) {
  const prod = PROD[l?.product] || (kind === "founder" ? "عضوية مؤسس" : "بلس");
  const free3 = String(l?.product || "").endsWith(".trial3");
  const amt = Number(l?.price) > 0 ? `${Number(l.price).toFixed(2)} ${!l.currency || l.currency === "SAR" ? "ريال" : l.currency}` : "";
  const nth = today ? ` · رقم ${today} اليوم` : "";
  if (free3 && SALE.includes(kind)) kind = "trial";
  switch (kind) {
    case "founder": case "plus": return { title: `💰 بيعة${amt ? ": " + amt : " جديدة"}`, body: prod + nth };
    case "convert": return { title: `💰 بيعة${amt ? ": " + amt : " جديدة"}`, body: `${prod}، دفع بعد التجربة${nth}` };
    case "renew": return { title: `💰 تجديد${amt ? ": " + amt : ""}`, body: prod + nth };
    case "trial": return { title: "تجربة مجانية (ما دفع)", body: free3 ? "بدأ أول 3 أيام" : `بدأ أسبوع مجاني، وبعده ${prod}${amt ? " " + amt : ""}` };
    case "cancel": return { title: "إلغاء تجديد", body: l?.trial ? `ألغى وهو في التجربة (${prod})` : prod };
    case "refund": return { title: `استرجاع${amt ? ": " + amt : " مبلغ"}`, body: `أبل رجّعت المبلغ (${prod})` };
    case "manual": return { title: "عضوية يدوية (بدون دفع)", body: "عضوية مؤسس" };
    case "basic": return { title: "تفعيل كود", body: "من متجر زد" };
    default: return { title: "لوحة فورما", body: kind };
  }
}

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

// إنذار الخراب (جدول watch_alerts، يكتبه _watch_run كل 15 دقيقة). نفس الفكرة: ترسل بس اللي ما انرسل
async function watch() {
  const { data: rows } = await db.from("watch_alerts").update({ sent_at: new Date().toISOString() })
    .is("sent_at", null).gte("at", new Date(Date.now() - 6 * 3600e3).toISOString()).select("*");
  if (!rows || !rows.length) return 0;
  const { data: subs } = await db.from("admin_push").select("*");
  let sent = 0;
  for (const s of subs || []) for (const w of rows) {
    if (await push(s, JSON.stringify({ title: w.title, body: w.body, url: ADMIN, tag: "forma-watch-" + w.key }))) sent++;
  }
  return sent;
}

// تقييم المتجر السعودي من صفحة أبل العامة، مرة باليوم
async function rating() {
  const d = new Date(Date.now() + 3 * 3600e3).toISOString().slice(0, 10);
  const { count } = await db.from("app_rating").select("d", { count: "exact", head: true }).eq("d", d);
  if (count) return;
  try {
    const r = await fetch("https://itunes.apple.com/lookup?id=6840184385&country=sa", { signal: AbortSignal.timeout(8000) });
    const a = (await r.json())?.results?.[0];
    if (a && Number.isFinite(a.userRatingCount)) {
      await db.from("app_rating").upsert({ d, avg: Math.round((a.averageUserRating || 0) * 100) / 100, n: a.userRatingCount });
    }
  } catch (_) { /* نعيدها المرة الجاية */ }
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
    const ok = await push(s, JSON.stringify({ title: "لوحة فورما", body: "شغال. «💰 بيعة» يعني دفع، و«تجربة مجانية» يعني ما دفع شي.", url: ADMIN, tag: "forma-sale-test" }));
    return json(ok ? { ok: true } : { err: "send" });
  }

  const watched = await watch();
  await rating();

  // الصفوف الجديدة (نعلّمها مرسلة قبل الإرسال عشان ما تتكرر لو انصحت الدالة مرتين)
  const since = new Date(Date.now() - 3600e3).toISOString();
  const { data: rows } = await db.from("sale_alerts").update({ sent_at: new Date().toISOString() })
    .is("sent_at", null).gte("created_at", since).select("*");
  if (!rows || !rows.length) return json({ sent: 0, watched });
  rows.sort((a: any, b: any) => a.id - b.id);

  // المنتج والمبلغ من سطر العضوية
  const { data: lic } = await db.from("licenses").select("hash,product,price,currency,trial").in("hash", rows.map((x: any) => x.hash));
  const by = new Map((lic || []).map((l: any) => [l.hash, l]));
  const isTrial = (x: any) => x.kind === "trial" || String((by.get(x.hash) as any)?.product || "").endsWith(".trial3");

  // بيعات اليوم بتوقيت الرياض: دفعات حقيقية من أبل بس، بدون التجارب
  const r = new Date(Date.now() + 3 * 3600e3);
  const dayStart = new Date(Date.UTC(r.getUTCFullYear(), r.getUTCMonth(), r.getUTCDate()) - 3 * 3600e3).toISOString();
  const { count } = await db.from("iap_payments").select("tx", { count: "exact", head: true })
    .eq("env", "Production").neq("kind", "trial").gt("price", 0).is("revoked_at", null).gte("at", dayStart);

  let msgs: { title: string; body: string; tag: string }[];
  if (rows.length > 3) {
    const free = rows.filter(isTrial).length;
    const sold = rows.filter((x: any) => SALE.includes(x.kind) && !isTrial(x)).length;
    const rest = rows.length - free - sold;
    msgs = [{
      title: sold ? `💰 ${cnt(sold, "بيعة", "بيعتين", "بيعات")}` : free ? `${cnt(free, "تجربة مجانية", "تجربتين مجانية", "تجارب مجانية")} (ما دفعوا)` : "تحديثات جديدة",
      body: [sold && free ? cnt(free, "تجربة مجانية", "تجربتين مجانية", "تجارب مجانية") : "", rest ? cnt(rest, "تحديث ثاني", "تحديثين ثانية", "تحديثات ثانية") : ""].filter(Boolean).join("، ") || "افتح اللوحة للتفاصيل",
      tag: "forma-sale-many",
    }];
  } else msgs = rows.map((x: any) => ({ ...message(x.kind, by.get(x.hash), count || 0), tag: "forma-sale-" + x.id }));

  const { data: subs } = await db.from("admin_push").select("*");
  let sent = 0;
  for (const s of subs || []) {
    for (const m of msgs) if (await push(s, JSON.stringify({ ...m, url: ADMIN }))) sent++;
  }
  return json({ alerts: rows.length, sent });
});
