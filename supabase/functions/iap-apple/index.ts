// FORMA: تأكيد الشراء من أبل وربطه بالحساب.
// التطبيق يرسل رقم العملية، واحنا نسأل أبل مباشرة (App Store Server API) عن العملية،
// فما نثق بأي شي يجي من الجوال. إذا العملية صحيحة وغير مسترجعة، نعطي الحساب العضوية (iap_grant).
//
// الأسرار (Supabase ← Edge Functions ← Secrets)، يضيفها جواد:
//   APPLE_ISSUER_ID    من App Store Connect ← Users and Access ← Integrations ← In-App Purchase
//   APPLE_KEY_ID       رقم المفتاح
//   APPLE_PRIVATE_KEY  محتوى ملف .p8 كامل
//   APPLE_BUNDLE_ID    اختياري، الافتراضي com.alageel.forma
// SUPABASE_URL و SUPABASE_ANON_KEY و SUPABASE_SERVICE_ROLE_KEY يحطها Supabase تلقائي.

import { appleTx, syncCustomer, BUNDLE, PRODUCTS, SUBS } from "../_shared/apple.ts";

const SB = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ err: "method" }, 405);
  // من المستخدم؟ من توكن حسابه
  const auth = req.headers.get("authorization") || "";
  const u = await fetch(SB + "/auth/v1/user", { headers: { apikey: ANON, Authorization: auth } });
  if (!u.ok) return json({ err: "auth" }, 401);
  const user = await u.json();
  let id = "";
  try { id = String((await req.json()).transaction_id || "").replace(/\D/g, ""); } catch { /* */ }
  if (!id) return json({ err: "bad" }, 400);
  try {
    const tx = await appleTx(id);
    if (!tx) return json({ err: "notfound" });
    const pid = String(tx.productId);
    if (tx.bundleId !== BUNDLE || (!PRODUCTS.includes(pid) && !SUBS.includes(pid))) return json({ err: "product" });
    if (tx.revocationDate) return json({ err: "revoked" });
    // لو التطبيق ربط الشراء بحساب (appAccountToken = رقم الحساب)، ما يقدر حساب ثاني ياخذه
    const owner = String(tx.appAccountToken || "").toLowerCase();
    if (owner && owner !== String(user.id || "").toLowerCase()) {
      // صاحب الشراء حذف حسابه وفتح واحد جديد: الشراء شراءه (شرط أبل)، فنسمح إذا الحساب القديم ما عاد موجود
      if (!/^[0-9a-f-]{36}$/.test(owner)) return json({ err: "taken" });
      const o = await fetch(SB + "/auth/v1/admin/users/" + owner, { headers: { apikey: SERVICE, Authorization: "Bearer " + SERVICE } });
      if (o.status !== 404) return json({ err: "taken" });
    }
    // سجل الدفعات والسعر ونوع الاشتراك (للوحة). لو فشل ما يوقف الشراء.
    try { await syncCustomer(id); } catch (e) { console.error("sync", (e as Error).message); }
    // كود خصم مسوّق (offerType 3 = Offer Code): نحفظه على سطر العضوية للعمولة
    const offer = Number(tx.offerType) === 3 && tx.offerIdentifier ? String(tx.offerIdentifier).slice(0, 64) : null;
    const tagOffer = async (hash: string) => {
      if (!offer) return;
      await fetch(SB + "/rest/v1/licenses?hash=eq." + encodeURIComponent(hash), {
        method: "PATCH",
        headers: { "Content-Type": "application/json", apikey: SERVICE, Authorization: "Bearer " + SERVICE },
        body: JSON.stringify({ offer_code: offer }),
      });
    };
    if (SUBS.includes(pid)) {
      // فورما بلس: نعطي الحساب الخطة لين تاريخ الانتهاء من أبل
      const exp = Number(tx.expiresDate || 0);
      if (!exp || exp < Date.now()) return json({ err: "expired" });
      const r = await fetch(SB + "/rest/v1/rpc/iap_grant_sub", {
        method: "POST",
        headers: { "Content-Type": "application/json", apikey: SERVICE, Authorization: "Bearer " + SERVICE },
        body: JSON.stringify({ p_user: user.id, p_ref: String(tx.originalTransactionId), p_until: new Date(exp).toISOString() }),
      });
      const out = await r.json();
      await tagOffer("apple-sub:" + String(tx.originalTransactionId));
      return json(out);
    }
    const r = await fetch(SB + "/rest/v1/rpc/iap_grant", {
      method: "POST",
      headers: { "Content-Type": "application/json", apikey: SERVICE, Authorization: "Bearer " + SERVICE },
      body: JSON.stringify({ p_user: user.id, p_ref: String(tx.originalTransactionId), p_source: "apple" }),
    });
    const out = await r.json();
    await tagOffer("apple:" + String(tx.originalTransactionId));
    return json(out);
  } catch (e) {
    console.error("iap-apple", (e as Error).message);
    return json({ err: "server" }, 502);
  }
});
