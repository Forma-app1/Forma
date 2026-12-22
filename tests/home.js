// Landing page (home.html): new visitors land here, existing users never do, and the live calculator works.
const { check } = require("./lib");
const { serve } = require("./smoke");

module.exports = async function home() {
  let chromium;
  try { ({ chromium } = require("playwright")); } catch (e) { console.log("\n[home] SKIP: playwright not installed"); return; }
  const srv = await serve(), base = "http://127.0.0.1:" + srv.address().port + "/";
  const browser = await chromium.launch();
  const IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1";
  const open = async (path, store, userAgent) => {
    const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, locale: "ar-SA", isMobile: true, hasTouch: true, serviceWorkers: "block", ...(userAgent ? { userAgent } : {}) });
    const page = await ctx.newPage(); page.errors = []; page.sent = [];
    page.on("pageerror", e => page.errors.push(e.message));
    await page.route(/fonts\.googleapis|fonts\.gstatic|jsdelivr/, r => r.abort());
    await page.route(/supabase\.co/, r => { page.sent.push(r.request().postData() || ""); return r.fulfill({ status: 200, contentType: "application/json", body: "null" }); });
    if (store) await page.addInitScript(o => { for (const k in o) localStorage.setItem(k, o[k]); }, store);
    await page.goto(base + path, { waitUntil: "load" }); await page.waitForTimeout(500);
    return { ctx, page, at: () => page.url().replace(base, "/") };
  };
  try {
    console.log("\n[home]");
    let t = await open("");
    check("new visitor lands on home.html", t.at() === "/home.html", t.at());
    check("shows the App Store button on the first screen", await t.page.$eval(".hero .get", e => e.getBoundingClientRect().bottom <= innerHeight && e.href.includes("id6840184385")));
    const total = () => t.page.$eval("#k", e => +e.textContent.replace(/,/g, ""));
    check("example meal has a total", (await total()) > 500, String(await total()));
    await t.page.fill("#q", "بيضتين وخبز بر"); await t.page.waitForTimeout(700);
    check("typing recalculates (2 eggs + bread)", (await total()) === 315, String(await total()));
    await t.page.fill("#q", "زززز"); await t.page.waitForTimeout(700);
    check("unknown food says so, no made up number", (await total()) === 0 && /ما عرفناها/.test(await t.page.innerText("#li")));
    check("typed text is never sent", !t.page.sent.some(b => /بيض|زززز|كبسة/.test(b)) && t.page.sent.some(b => /home_view/.test(b)));
    check("no sideways scroll", await t.page.evaluate(() => innerWidth === 390 && document.documentElement.scrollWidth <= 390));
    await t.page.click(".acc"); await t.page.waitForTimeout(500);
    check("«عندي حساب» opens the app login", await t.page.isVisible(".fg"));
    await t.page.goto(base); await t.page.waitForTimeout(400);
    check("after that the app opens directly", t.at() === "/", t.at());
    check("no page errors", !t.page.errors.length, t.page.errors.join(" | ")); await t.ctx.close();

    t = await open("?s=tiktok");
    check("campaign tag is kept", t.at() === "/home.html?s=tiktok", t.at());
    check("campaign tag is counted", t.page.sent.some(b => /"s":"tiktok"/.test(b))); await t.ctx.close();
    t = await open("", { forma_lic: "CI-TEST" });
    check("existing user stays in the app", t.at() === "/", t.at()); await t.ctx.close();
    t = await open("", { forma_dev: "abc", "forma-v2": JSON.stringify({ profile: null, days: {} }), "forma-inst-skip": "1" });
    check("opened the site before but never signed up: sees home.html", t.at() === "/home.html", t.at()); await t.ctx.close();
    t = await open("?go=food");
    check("notification links stay in the app", t.at() === "/?go=food" || t.at() === "/", t.at()); await t.ctx.close();
    // آيفون: «عندي حساب» لازم يوصل لتسجيل الدخول، مو لخطوات التثبيت القديمة
    t = await open("", null, IPHONE);
    check("iPhone: new visitor lands on home.html", t.at() === "/home.html", t.at());
    await t.page.click(".acc"); await t.page.waitForTimeout(600);
    check("iPhone: «عندي حساب» offers the App Store app, no install steps", !!(await t.page.$('.ins-app a[href*="id6840184385"]')) && !(await t.page.$(".ins-steps")));
    await t.page.click("#instSkip"); await t.page.waitForTimeout(500);
    check("iPhone: login opens in one tap", await t.page.isVisible(".fg #faMail"));
    check("iPhone: login also links to the app", await t.page.isVisible(".fg .fg-app"));
    await t.page.goto(base); await t.page.waitForTimeout(500);
    check("iPhone: next visit goes straight to login", await t.page.isVisible(".fg #faMail"));
    check("iPhone: no page errors", !t.page.errors.length, t.page.errors.join(" | ")); await t.ctx.close();
    t = await open("?app=1", null, IPHONE.replace("18_6", "17_5").replace("26.0", "17.5"));
    check("old iPhone (iOS 17) still gets the browser install", !!(await t.page.$(".ins-steps")) && !(await t.page.$(".ins-app"))); await t.ctx.close();
    t = await open("#access_token=x&refresh_token=y");
    check("sign-in return is not redirected", !/home/.test(t.at()), t.at()); await t.ctx.close();
  } finally { await browser.close(); srv.close(); }
};
