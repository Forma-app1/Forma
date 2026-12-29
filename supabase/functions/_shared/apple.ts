// FORMA: كل التعامل مع App Store Server API في مكان واحد (iap-apple و apple-notify).
// القاعدة: ما نثق بشي يجي من الجوال أو من إشعار. نسأل أبل مباشرة ونكتب اللي تقوله.
//
// الأسرار (موجودة من قبل): APPLE_ISSUER_ID و APPLE_KEY_ID و APPLE_PRIVATE_KEY، و APPLE_BUNDLE_ID اختياري.

export const BUNDLE = Deno.env.get("APPLE_BUNDLE_ID") || "com.alageel.forma";
export const PRODUCTS = ["sa.forma.app.founder"];
// اشتراكات بلس، ومعها نسخة المؤسسين المخفضة (نفس المجموعة)
export const SUBS = ["sa.forma.app.plus.yearly", "sa.forma.app.plus.monthly", "sa.forma.app.plus.yearly.founder", "sa.forma.app.plus.monthly.founder", "sa.forma.app.plus.weekly"];
// سعر القائمة لو أبل ما رجعت السعر (ريال، شامل الضريبة)
export const LIST: Record<string, number> = {
  "sa.forma.app.founder": 34.99,
  "sa.forma.app.plus.monthly": 14.99,
  "sa.forma.app.plus.yearly": 79.99,
  "sa.forma.app.plus.monthly.founder": 9.99,
  "sa.forma.app.plus.yearly.founder": 59.99,
  "sa.forma.app.plus.weekly": 12.99,
};

const SB = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const HOST: Record<string, string> = { Production: "api.storekit.itunes.apple.com", Sandbox: "api.storekit-sandbox.itunes.apple.com" };

const b64url = (b: ArrayBuffer | Uint8Array) =>
  btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const enc = (o: unknown) => b64url(new TextEncoder().encode(JSON.stringify(o)));

// يقرأ محتوى JWS. نستخدمه بس على ردود أبل اللي جت عبر TLS مباشرة، أو لنطلع رقم العملية من إشعار ثم نسأل أبل.
export function jwsBody(s: unknown): any {
  const p = String(s || "").split(".")[1] || "";
  const b = atob(p.replace(/-/g, "+").replace(/_/g, "/"));
  return JSON.parse(new TextDecoder().decode(Uint8Array.from(b, (c) => c.charCodeAt(0))));
}

let cached: { t: string; exp: number } | null = null;
async function appleToken(): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.exp - 60 > now) return cached.t;
  const pem = (Deno.env.get("APPLE_PRIVATE_KEY") || "").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const head = enc({ alg: "ES256", kid: Deno.env.get("APPLE_KEY_ID"), typ: "JWT" });
  const body = enc({ iss: Deno.env.get("APPLE_ISSUER_ID"), iat: now, exp: now + 900, aud: "appstoreconnect-v1", bid: BUNDLE });
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(head + "." + body));
  cached = { t: head + "." + body + "." + b64url(sig), exp: now + 900 };
  return cached.t;
}

export async function apple(env: string, path: string, init: RequestInit = {}) {
  const t = await appleToken();
  return fetch(`https://${HOST[env] || HOST.Production}${path}`, { ...init, headers: { ...(init.headers || {}), Authorization: "Bearer " + t } });
}

// العملية من أبل: الإنتاج أول، وبعدها sandbox (TestFlight)
export async function appleTx(id: string): Promise<Record<string, any> | null> {
  for (const env of ["Production", "Sandbox"]) {
    const r = await apple(env, `/inApps/v1/transactions/${encodeURIComponent(id)}`);
    if (env === "Production" && (r.status === 404 || r.status === 401)) continue;
    if (r.status === 404) return null;
    if (!r.ok) throw new Error("apple " + env + " " + r.status);
    return jwsBody((await r.json()).signedTransactionInfo);
  }
  return null;
}

async function rpc(fn: string, args: Record<string, unknown>) {
  const r = await fetch(`${SB}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: SERVICE, Authorization: "Bearer " + SERVICE },
    body: JSON.stringify(args),
  });
  if (!r.ok) throw new Error(fn + " " + r.status + " " + (await r.text()).slice(0, 200));
  return r.json().catch(() => null);
}

// اسم عرض المسوّق (offerType 3 = Offer Code) من كل عمليات الاشتراك، مو من العملية الأخيرة بس.
// كذا ينحفظ لو اشترى بدون حساب، أو كان الدفع بالكود بعد أيام مجانية. وبعد ما ينحفظ، كل التجديدات تنحسب له.
export const offerOf = (list: any[]): string | null => {
  const o = list.filter((t) => Number(t.offerType) === 3 && t.offerIdentifier).sort((a, b) => Number(a.purchaseDate) - Number(b.purchaseDate)).pop();
  return o ? String(o.offerIdentifier).slice(0, 64) : null;
};
async function tagOffer(hash: string, list: any[]) {
  const offer = offerOf(list);
  if (!offer) return;
  const r = await fetch(`${SB}/rest/v1/licenses?hash=eq.${encodeURIComponent(hash)}`, {
    method: "PATCH",
    headers: { "Content-Type": "application/json", apikey: SERVICE, Authorization: "Bearer " + SERVICE },
    body: JSON.stringify({ offer_code: offer }),
  });
  if (!r.ok) throw new Error("offer " + r.status);
}

const iso = (ms: unknown) => (ms ? new Date(Number(ms)).toISOString() : null);
const isTrial = (t: any) => t.offerDiscountType === "FREE_TRIAL" || (Number(t.offerType) === 1 && Number(t.price || 0) === 0);
const priceOf = (t: any) => (isTrial(t) ? 0 : t.price != null ? Number(t.price) / 1000 : LIST[t.productId] ?? 0);

// يزامن كل مشتريات العميل صاحب هالعملية: سجل الدفعات + حالة العضوية في licenses.
// يرجع ملخص قصير. آمن لو انعاد (كله upsert). quiet: بدون تنبيه شراء (للمزامنة القديمة).
export async function syncCustomer(txId: string, quiet = false) {
  const first = await appleTx(txId);
  if (!first || first.bundleId !== BUNDLE) return { err: "notfound" };
  const env = String(first.environment || "Production");

  // كل عمليات العميل (شراء، تجربة، تجديد، مسترجع)
  const txs: any[] = [];
  let rev = "";
  for (let i = 0; i < 20; i++) {
    const r = await apple(env, `/inApps/v2/history/${encodeURIComponent(txId)}?sort=ASCENDING${rev ? "&revision=" + encodeURIComponent(rev) : ""}`);
    if (!r.ok) throw new Error("history " + r.status);
    const j = await r.json();
    for (const s of j.signedTransactions || []) txs.push(jwsBody(s));
    if (!j.hasMore) break;
    rev = j.revision;
  }
  const mine = txs.filter((t) => t.bundleId === BUNDLE && (PRODUCTS.includes(t.productId) || SUBS.includes(t.productId)));
  if (!mine.length) mine.push(first);

  // سجل الدفعات
  await rpc("iap_pay_upsert", {
    p_rows: mine.map((t) => ({
      tx: String(t.transactionId),
      orig: String(t.originalTransactionId),
      product: t.productId,
      kind: isTrial(t) ? "trial" : t.transactionReason === "RENEWAL" ? "renew" : "buy",
      price: priceOf(t),
      currency: t.currency || "SAR",
      env,
      at: iso(t.purchaseDate),
      revoked_at: iso(t.revocationDate),
    })),
  });

  // حالة التجديد التلقائي لكل اشتراك
  const renew: Record<string, any> = {};
  if (mine.some((t) => SUBS.includes(t.productId))) {
    const r = await apple(env, `/inApps/v1/subscriptions/${encodeURIComponent(txId)}`);
    if (r.ok) {
      for (const g of (await r.json()).data || []) for (const l of g.lastTransactions || []) {
        renew[String(l.originalTransactionId)] = { status: l.status, info: l.signedRenewalInfo ? jwsBody(l.signedRenewalInfo) : {} };
      }
    }
  }

  // نحدّث سطر العضوية لكل عملية أصلية
  const byOrig = new Map<string, any[]>();
  for (const t of mine) {
    const k = String(t.originalTransactionId);
    if (!byOrig.has(k)) byOrig.set(k, []);
    byOrig.get(k)!.push(t);
  }
  const out: string[] = [];
  for (const [orig, list] of byOrig) {
    list.sort((a, b) => Number(a.purchaseDate) - Number(b.purchaseDate));
    const last = list[list.length - 1];
    if (SUBS.includes(last.productId)) {
      const live = list.filter((t) => !t.revocationDate);
      const until = Math.max(0, ...live.map((t) => Number(t.expiresDate || 0)));
      const firstTrial = list.find(isTrial);
      const paidAfterTrial = firstTrial ? list.find((t) => !isTrial(t) && !t.revocationDate && Number(t.purchaseDate) >= Number(firstTrial.purchaseDate)) : null;
      const rn = renew[orig];
      await rpc("iap_sync_sub", {
        p_ref: orig,
        p_started: iso(list[0].purchaseDate),
        p_until: iso(until || Number(last.expiresDate || 0)),
        p_product: last.productId,
        p_price: priceOf(last) || LIST[last.productId] || 0,
        p_currency: last.currency || "SAR",
        p_env: env,
        p_trial: isTrial(last) && !last.revocationDate,
        p_auto_renew: rn ? Number(rn.info.autoRenewStatus) === 1 : null,
        p_converted_at: paidAfterTrial ? iso(paidAfterTrial.purchaseDate) : null,
        p_revoked_at: !live.length ? iso(last.revocationDate) : null,
        p_quiet: quiet,
      });
      await tagOffer("apple-sub:" + orig, list);
      out.push("sub:" + orig);
    } else {
      await rpc("iap_sync_buy", {
        p_ref: orig,
        p_at: iso(list[0].purchaseDate),
        p_product: last.productId,
        p_price: priceOf(list[0]),
        p_currency: list[0].currency || "SAR",
        p_env: env,
        p_revoked_at: iso(last.revocationDate),
        p_quiet: quiet,
      });
      await tagOffer("apple:" + orig, list);
      out.push("buy:" + orig);
    }
  }
  return { ok: true, env, txs: mine.length, rows: out };
}
