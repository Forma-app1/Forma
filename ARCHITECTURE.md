# FORMA: هيكل الكود

الهدف: نفس الكود يشتغل اليوم كـ Web App، وبكرة يتحول لتطبيق App Store و Google Play بدون إعادة كتابة.

## الطبقات

| الطبقة | الملف | وش فيها | تتغير لما نصير تطبيق؟ |
|---|---|---|---|
| البيانات الثابتة | `foods.js` `programs.js` `smart.js` | الأكلات، المطاعم، البرامج، فهم الكلام | لا |
| المنطق | `lib/coach.js` (+ دوال الحساب في `app.js`) | نصايح فورما، حساب السعرات والبروتين | لا |
| الجهاز | `lib/platform.js` | التخزين، رقم الجهاز، الاهتزاز، الكاميرا والصور | **نعم، هذا الملف بس** |
| السحابة | `lib/cloud.js` | التفعيل، المزامنة، تصوير الأكل | لا (نفس الـ API) |
| الواجهة | `app.js` `plus.css` `index.html` | الشاشات والأزرار | لا |
| الإعدادات | `jawad/config.js` | برامج جواد وفواز، اسم التخزين | لا |

القاعدة: `app.js` ما يكلم `localStorage` ولا `fetch` ولا الكاميرا مباشرة. كل شي يمر عبر `FORMA_PLATFORM` و `FORMA_CLOUD`.

## البيانات

- كل بيانات المستخدم في كائن واحد `S` (الملف، الأيام، الأكل، التمارين، الملاحظات).
- ينحفظ في الجهاز تحت اسم `CFG.store` (العامة `forma-v2`، نسخة جواد `forma-jawad`).
- كل حفظ يحط `S._ts` (وقت التعديل). المزامنة تعتمد عليه: الأحدث يفوز.

## السحابة (Supabase)

- `supabase/schema.sql`: الجداول والدوال. كل الجداول مقفلة، والوصول عبر RPC فقط.
  - `activate`: تفعيل الكود على جهازين. جهاز ما ظهر 30 يوم يفسح مكانه (تغيير الجوال).
  - `sync_pull` / `sync_push`: نسخة البيانات مربوطة بالكود و`slot` (اسم النسخة).
  - `photo_allow`: حد يومي لتصوير الأكل (8 باليوم).
- `supabase/functions/food-photo`: الصور والنص والمنيو وجدول القيم. يرجع الأصناف والسعرات.
  - المزودين بالترتيب: OpenRouter (`OPENROUTER_API_KEY`) ثم Gemini (`GEMINI_API_KEY`) ثم Claude (`ANTHROPIC_API_KEY`). إذا خلص رصيد واحد ينتقل للي بعده.
  - المفاتيح في Supabase Secrets. ما تنحط في الكود أبد.
  - `FORMA_OR_MODELS` نماذج OpenRouter (الأول أساسي والباقي احتياط، 3 بالكثير).
  - الحدود: `FORMA_DAILY` (صور باليوم، 8) و `FORMA_MONTHLY` (صور بالشهر، 30) و `FORMA_TEXT_DAILY` (نص باليوم، 150، دالة `acc_text_allow`).

## النسختين

- العامة `/`: فيها شاشة الكود `gate.js`.
- جواد `/jawad/`: بدون كود، فيها `config.js`. يربط كوده من «ملفي» عشان المزامنة والتصوير.
- النسختين تستخدم نفس `app.js` و `plus.css` من الجذر (نسخة جواد تحملها من `../`). ما فيه نسخ مكررة.
- **مع كل تحديث غيّر رقم `CACHE` في `sw.js` و `jawad/sw.js`** (نفس الرقم).

## الاختبارات والنشر

- `node tests/run.js`: فحوصات النشر (رقم الكاش، ترتيب الأكلات، الملفات موجودة)، اختبار فهم الكلام، واختبار متصفح يمر على التطبيق ويتأكد إن البيانات تنحفظ.
- `node tests/run.js --no-browser`: بدون المتصفح (أسرع).
- GitHub Actions يشغلها مع كل رفع (`.github/workflows/ci.yml`).
- تعديلات القاعدة في `supabase/migrations/` بالتاريخ. `schema.sql` هو الأساس القديم.
- السيرفر يحفظ آخر 30 نسخة من بيانات كل مستخدم في `user_data_hist`، فأي بيانات انكتب فوقها ترجع.

## التحويل لتطبيق (Capacitor)

1. `npm i @capacitor/core @capacitor/cli @capacitor/ios @capacitor/android` ثم `npx cap init FORMA sa.forma.app --web-dir=.`
2. انسخ ملفات الويب كما هي. احذف `sw.js` من نسخة التطبيق (التطبيق يشتغل بدون نت أصلا).
3. في `lib/platform.js` بدّل:
   - `kv` إلى `@capacitor/preferences` (أو SQLite لو كبرت البيانات).
   - `haptic` جاهز: يكتشف `Capacitor.Plugins.Haptics` لحاله.
   - `pickImage` إلى `@capacitor/camera`.
4. `gate.js` يتبدل بشراء داخل التطبيق (In-App Purchase) يرجع نفس كود التفعيل، والباقي يبقى.
5. `capacitor://localhost` مضاف أصلا في CORS حق `food-photo`.
