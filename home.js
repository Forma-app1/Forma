// صفحة التعريف: حاسبة حية بنفس قاعدة الأكل ونفس فهم الكتابة في التطبيق، وعداد زيارات بدون بيانات شخصية.
(function(){
"use strict";
var RAW=window.FORMA_FOODS||{},R=window.FORMA_RESTAURANTS||[],F=[];
// نفس بناء القائمة في app.js
function add(cat,r,store){F.push({fid:"b"+F.length,n:r[0],cat:cat,u:r[1],k:r[2],p:r[3],c:r[4],f:r[5],store:store})}
Object.keys(RAW).forEach(function(cat){RAW[cat].forEach(function(r){
  add(cat,r,R.includes(cat)?cat:/الحطب/.test(r[0])?"الحطب":/المراعي/.test(r[0])?"المراعي":/ندى/.test(r[0])?"ندى":null)})});
(window.FORMA_FOODS_ADD||[]).forEach(function(x){add(x[0],x[1],R.includes(x[0])?x[0]:null)});
var ctx={foods:F,stores:R.concat(["الحطب","المراعي","ندى"]),recent:[],lastAmt:{},learned:{}};
var $=function(i){return document.getElementById(i)},fmt=function(n){return Math.round(n).toLocaleString("en-US")};
function label(f,a){
  if(f.u==="g")return fmt(a)+" جم";
  if(f.u==="sp")return a===.5?"نص ملعقة":a===1?"ملعقة":a===2?"ملعقتين":a+" ملاعق";
  return a===.5?"نص حبة":a===1?"حبة":a===2?"حبتين":a+" حبات";
}
function li(){return document.createElement("li")}
function calc(text){
  var out=window.FORMA_SAY?window.FORMA_SAY.parse(text,ctx):{items:[],miss:[]},t={k:0,p:0,c:0,f:0},ul=$("li"),n=0;
  ul.textContent="";
  out.items.forEach(function(it){
    var f=it.f;if(!f)return;n++;
    var m=f.u==="g"?it.amt/100:it.amt,k=(f.k||0)*m,row=li();
    t.k+=k;t.p+=(f.p||0)*m;t.c+=(f.c||0)*m;t.f+=(f.f||0)*m;
    [["b",f.n],["small",label(f,it.amt)],["i",""],["span",fmt(k)]].forEach(function(x){var e=document.createElement(x[0]);e.textContent=x[1];row.appendChild(e)});
    ul.appendChild(row);
  });
  if(!n||out.miss.length){
    var r=li();r.className="miss";
    r.textContent=n?"ما عرفنا «"+out.miss.join("، ")+"» هنا. في التطبيق تصورها أو تضيفها بنفسك.":"ما عرفناها هنا. جرّب تكتبها بشكل ثاني، مثل: صحن كبسة دجاج.";
    ul.appendChild(r);
  }
  $("k").textContent=fmt(t.k);$("p").textContent=fmt(t.p);$("c").textContent=fmt(t.c);$("fa").textContent=fmt(t.f);
  return n;
}

/* عداد: رقم عشوائي للجهاز واسم الحدث بس. اللي كتبه الزائر ما ينرسل */
var API="https://ywqguielxzzpqubgneoa.supabase.co/rest/v1/rpc/log_events",PUB="sb_publishable_aq-qeqG_fzGVm88wx1XA5w_tX6-Ddcn";
function id(){
  // الاسم ما يبدأ بـ forma عمدا: index.html يعتبر أي مفتاح forma مستخدم قديم
  try{var v=localStorage.getItem("hb_id");if(/^[0-9a-f]{16}$/.test(v||""))return v}catch(e){}
  var a=new Uint8Array(8);crypto.getRandomValues(a);
  v=Array.from(a,function(b){return("0"+b.toString(16)).slice(-2)}).join("");
  try{localStorage.setItem("hb_id",v)}catch(e){}
  return v;
}
var me=id(),src=(location.search.match(/[?&]s=([a-z0-9_]{1,20})/i)||[])[1]||"";
function ev(n,p){
  try{fetch(API,{method:"POST",keepalive:true,headers:{"Content-Type":"application/json",apikey:PUB,Authorization:"Bearer "+PUB},
    body:JSON.stringify({p_install:me,p_platform:"web",p_ver:"home1",p_events:[{n:n,p:Object.assign({s:src},p||{}),t:Date.now()}]})}).catch(function(){})}catch(e){}
}
var q=$("q"),used=0,tm;
function run(how){var n=calc(q.value.trim());if(!used++)ev("home_calc",{how:how,n:n})}
$("f").addEventListener("submit",function(e){e.preventDefault();clearTimeout(tm);if(q.value.trim()){q.blur();run("type")}else q.focus()});
q.addEventListener("focus",function(){q.select()});
q.addEventListener("input",function(){clearTimeout(tm);tm=setTimeout(function(){if(q.value.trim().length>2)run("type")},450)});
$("try").addEventListener("click",function(e){if(e.target.tagName!=="BUTTON")return;q.value=e.target.textContent;run("tap")});
document.addEventListener("click",function(e){var a=e.target.closest&&e.target.closest("[data-ev]");if(a)ev(a.dataset.ev,a.dataset.at?{at:a.dataset.at}:{})});
calc(q.value);
ev("home_view",{os:/iPhone|iPad|iPod/.test(navigator.userAgent)?"ios":/Android/.test(navigator.userAgent)?"android":"other"});
})();
