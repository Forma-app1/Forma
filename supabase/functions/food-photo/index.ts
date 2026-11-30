// FORMA: تقدير سعرات الأكل من صورة.
// يستخدم Gemini إذا GEMINI_API_KEY موجود، وإلا Claude بـ ANTHROPIC_API_KEY.
// المفاتيح تنحط في Secrets حق Supabase، وما تطلع للتطبيق أبد.
// كل طلب يتأكد من الكود والجهاز، وفيه حد يومي، وللحسابات حد شهري (acc_photo_allow).

const ORIGINS = ["https://forma-app1.github.io", "http://localhost:8765", "capacitor://localhost", "https://localhost"];
const MODEL = Deno.env.get("FORMA_MODEL") || "claude-haiku-5-5";
// أحدث Flash، وإذا ما اشتغل نرجع لـ Flash-Lite
const GEMINI_MODELS = (Deno.env.get("FORMA_GEMINI_MODEL") || "gemini-flash-latest,gemini-3.5-flash-lite").split(",").map((x) => x.trim()).filter(Boolean);
const DAILY = Number(Deno.env.get("FORMA_DAILY") || "8");
const MONTHLY = Number(Deno.env.get("FORMA_MONTHLY") || "30");

function cors(req: Request) {
  const o = req.headers.get("origin") || "";
  return {
    "Access-Control-Allow-Origin": ORIGINS.includes(o) ? o : ORIGINS[0],
    "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

const SYSTEM = `You estimate food nutrition from a single photo for a Saudi fitness app.
Identify each distinct food or drink visible. Estimate the portion in grams from visual cues (plate size, utensils, hands, packaging).
Know Saudi and Gulf dishes well: kabsa, mandi, madfoon, saleeg, jareesh, mutabbaq, shawarma, broast, falafel, foul, tamees, dates, laban, karak, Arabic coffee, and chain meals (Albaik, Herfy, Kudu, Shawarmer, McDonald's, KFC).
Use typical restaurant/home cooking fats for Saudi food (rice dishes are cooked with oil or ghee).
If the image has no food, return {"food": false}.
Reply with ONLY one JSON object, no prose, in this shape:
{"food": true, "items": [{"name": "اسم الأكل بالعربي (قصير)", "grams": 250, "kcal": 400, "protein": 25, "carbs": 40, "fat": 15}], "confidence": "high|medium|low", "note": "ملاحظة قصيرة بالعربي عن أكبر مصدر للخطأ، مثل كمية الزيت"}
Numbers are for the visible portion, rounded. Names in Arabic.`;

function parse(text: string) {
  const a = text.indexOf("{"), b = text.lastIndexOf("}");
  if (a < 0 || b <= a) return null;
  try { return JSON.parse(text.slice(a, b + 1)); } catch { return null; }
}
const num = (v: unknown, max: number) => { const n = Math.round(Number(v)); return Number.isFinite(n) && n >= 0 ? Math.min(n, max) : 0; };

async function gemini(key: string, image: string, type: string): Promise<string | null> {
  for (const model of GEMINI_MODELS) {
    const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
      method: "POST",
      headers: { "x-goog-api-key": key, "content-type": "application/json" },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: SYSTEM }] },
        contents: [{ role: "user", parts: [{ inline_data: { mime_type: type, data: image } }, { text: "قدّر الأكل اللي في الصورة." }] }],
        generationConfig: { responseMimeType: "application/json", maxOutputTokens: 4096 },
      }),
    });
    if (!res.ok) { console.error("gemini", model, res.status, (await res.text()).slice(0, 400)); continue; }
    const out = await res.json();
    const parts = out?.candidates?.[0]?.content?.parts || [];
    const text = parts.filter((p: any) => typeof p.text === "string" && !p.thought).map((p: any) => p.text).join("\n");
    if (text) return text;
    console.error("gemini empty", model, JSON.stringify(out).slice(0, 400));
  }
  return null;
}

async function claude(key: string, image: string, type: string): Promise<string | null> {
  const ai = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({
      model: MODEL,
      max_tokens: 1200,
      system: SYSTEM,
      messages: [{
        role: "user",
        content: [
          { type: "image", source: { type: "base64", media_type: type, data: image } },
          { type: "text", text: "قدّر الأكل اللي في الصورة." },
        ],
      }],
    }),
  });
  if (!ai.ok) { console.error("anthropic", ai.status, await ai.text()); return null; }
  const out = await ai.json();
  return (out.content || []).filter((c: any) => c.type === "text").map((c: any) => c.text).join("\n");
}

Deno.serve(async (req) => {
  const h = cors(req);
  const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...h, "Content-Type": "application/json" } });
  if (req.method === "OPTIONS") return new Response("ok", { headers: h });
  if (req.method !== "POST") return json({ error: "method" }, 405);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "bad" }, 400); }
  const { code, device, image } = body || {};
  const type = ["image/jpeg", "image/png", "image/webp"].includes(body?.type) ? body.type : "image/jpeg";
  // التطبيق يرسل توكن الحساب بدل الكود
  const byAccount = typeof code !== "string";
  if ((!byAccount && typeof device !== "string") || typeof image !== "string" || image.length < 100 || image.length > 2_000_000) {
    return json({ error: "bad" }, 400);
  }

  const GKEY = Deno.env.get("GEMINI_API_KEY");
  const KEY = Deno.env.get("ANTHROPIC_API_KEY");
  if (!GKEY && !KEY) return json({ error: "nokey" }, 503);

  const SB = Deno.env.get("SUPABASE_URL")!, SR = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  let userId: string | null = null;
  if (byAccount) {
    const u = await fetch(`${SB}/auth/v1/user`, { headers: { apikey: Deno.env.get("SUPABASE_ANON_KEY")!, Authorization: req.headers.get("authorization") || "" } });
    if (!u.ok) return json({ error: "nolic" }, 403);
    userId = (await u.json()).id;
  }
  const gate = await fetch(`${SB}/rest/v1/rpc/${byAccount ? "acc_photo_allow" : "photo_allow"}`, {
    method: "POST",
    headers: { apikey: SR, Authorization: `Bearer ${SR}`, "Content-Type": "application/json" },
    body: JSON.stringify(byAccount ? { p_user: userId, p_max: DAILY, p_month: MONTHLY } : { p_code: code, p_device: device, p_max: DAILY }),
  });
  const ok = gate.ok ? await gate.json() : "server";
  if (ok !== "ok") return json({ error: ok }, ok === "limit" || ok === "month" ? 429 : ok === "nolic" ? 403 : 500);

  const text = GKEY ? await gemini(GKEY, image, type) : await claude(KEY!, image, type);
  if (text === null) return json({ error: "ai" }, 502);
  const r = parse(text);
  if (!r) { console.error("parse", text.slice(0, 500)); return json({ error: "ai" }, 502); }
  if (r.food === false) return json({ food: false, items: [] });

  const items = (Array.isArray(r.items) ? r.items : []).slice(0, 12).map((it: any) => ({
    name: String(it.name || "أكل").slice(0, 60),
    grams: num(it.grams, 3000),
    kcal: num(it.kcal, 5000),
    protein: num(it.protein, 400),
    carbs: num(it.carbs, 800),
    fat: num(it.fat, 400),
  })).filter((it: any) => it.kcal > 0);
  return json({ food: items.length > 0, items, confidence: ["high", "medium", "low"].includes(r.confidence) ? r.confidence : "medium", note: String(r.note || "").slice(0, 160) });
});
