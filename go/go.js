// رابط المسوّق: /Forma/go/?MH يطلع سعر السنوي والأسبوعي، وكل زر يفتح App Store والكود معبّى.
// القائمة في السيرفر (promo_lookup). بدون كود في الرابط: خانة يكتب فيها الكود.
(function(){
"use strict";
var SB="https://ywqguielxzzpqubgneoa.supabase.co/rest/v1/rpc/",PUB="sb_publishable_aq-qeqG_fzGVm88wx1XA5w_tX6-Ddcn";
var $=function(i){return document.getElementById(i)},show=function(i,on){$(i).hidden=!on};
var UA=navigator.userAgent,ios=/iPhone|iPod|iPad/.test(UA)||(/Macintosh/.test(UA)&&navigator.maxTouchPoints>1);
function rpc(n,b){return fetch(SB+n,{method:"POST",keepalive:n==="log_events",headers:{"Content-Type":"application/json",apikey:PUB,Authorization:"Bearer "+PUB},body:JSON.stringify(b)})}
// حروف إنجليزية وأرقام بس، والأرقام العربية تتحول
function clean(s){return String(s||"").replace(/[٠-٩]/g,function(d){return d.charCodeAt(0)-1632}).toUpperCase().replace(/[^A-Z0-9]/g,"").slice(0,20)}
function id(){
  try{var v=localStorage.getItem("hb_id");if(/^[0-9a-f]{16}$/.test(v||""))return v}catch(e){}
  var a=new Uint8Array(8);crypto.getRandomValues(a);
  v=Array.from(a,function(b){return("0"+b.toString(16)).slice(-2)}).join("");
  try{localStorage.setItem("hb_id",v)}catch(e){}
  return v;
}
var me=id();
function ev(n,p){try{rpc("log_events",{p_install:me,p_platform:"web",p_ver:"go1",p_events:[{n:n,p:p||{},t:Date.now()}]}).catch(function(){})}catch(e){}}
function link(code){return"https://apps.apple.com/redeem?ctx=offercodes&id=6840184385&code="+encodeURIComponent(code)}
var ALL=["wait","ask","ok","y","w","notes","phone"];
function only(){var a=[].slice.call(arguments);ALL.forEach(function(i){show(i,a.indexOf(i)>=0)})}
function ask(msg){only("ask");$("err").textContent=msg||"";show("err",!!msg)}
function apply(code,o){
  ev("promo_view",{code:o.name,os:ios?"ios":/Android/.test(UA)?"android":"other"});
  $("name").textContent=$("name2").textContent=o.name;
  if(!ios){only("phone");return}
  only.apply(null,["ok","notes"].concat(o.yearly?["y"]:[],o.weekly?["w"]:[]));
  if(o.yearly){$("yp").textContent=+o.yearly_sar;$("ya").href=link(o.yearly)}
  if(o.weekly){$("wp").textContent=+o.weekly_sar;$("wa").href=link(o.weekly)}
  if(!o.yearly||!o.weekly)$("lead").textContent="اضغط الزر، وتكمّل الدفع في App Store.";
  show("inapp",/TikTok|musical_ly|BytedanceWebview|Instagram|Snapchat|FBAN|FBAV|Twitter/i.test(UA));
  $("ya").onclick=function(){ev("promo_open",{code:o.name,plan:"yearly"})};
  $("wa").onclick=function(){ev("promo_open",{code:o.name,plan:"weekly"})};
}
function look(raw){
  var code=clean(raw);
  if(code.length<2){ask("الكود حروفه إنجليزية، مثل اللي وصلك.");return}
  only("wait");
  rpc("promo_lookup",{p_code:code}).then(function(r){if(!r.ok)throw 0;return r.json()}).then(function(o){
    if(o&&o.ok)return apply(code,o);
    ev("promo_miss",{code:code});ask("ما لقينا كود "+code+". تأكد من حروفه وجرّب مرة ثانية.");$("q").value=code;
  }).catch(function(){ask("ما قدرنا نتأكد من الكود. شيّك على النت وجرّب مرة ثانية.");$("q").value=code});
}
$("f").addEventListener("submit",function(e){e.preventDefault();$("q").blur();look($("q").value)});
$("other").addEventListener("click",function(){$("q").value="";ask();$("q").focus()});
// ?MH أو ?c=MH (تيك توك وغيره يضيفون أشياء بعدها مثل &utm_source)
var q=location.search.slice(1).split("&"),c="";
q.forEach(function(x){if(!c&&/^c=/.test(x))c=x.slice(2)});
if(!c&&q[0]&&q[0].indexOf("=")<0)c=q[0];
try{c=decodeURIComponent(c)}catch(e){}
c?look(c):ask();
})();
