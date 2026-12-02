import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {eligible,installAnalytics,PUBLIC_ANALYTICS} from "../assets/js/web-analytics.mjs";
const host="https://heartlandathleticsgroup.com",paths=["/","/about/","/events/","/programs/","/enforcers/","/gus-macker/","/partners/"];
for(const p of paths)assert.equal(eligible(host+p),true);
for(const p of ["/contact/","/recognition/","/admin/","/subscribe/email/","/preferences/","/unsubscribe/","/privacy/","/terms/","/unknown/","/?email=synthetic","/#secret","/events/?id=1","/events/#x","/events/index.html"])assert.equal(eligible(host+p),false,p);
assert.equal(eligible("http://heartlandathleticsgroup.com/"),false);
assert.equal(eligible("https://heartlandathleticsgroup.com.evil.invalid/"),false);
assert.equal(eligible(host+"/","https://search.example/"),true);
assert.equal(eligible(host+"/",host+"/events/"),true);
for(const ref of [host+"/admin/",host+"/preferences/",host+"/recognition/",host+"/?token=x","https://search.example/results","https://search.example/?q=x","https://search.example/#x","https://name:secret@search.example/","invalid"])assert.equal(eligible(host+"/",ref),false);
assert.equal(eligible(host+"/","",{globalPrivacyControl:true}),false);
assert.equal(eligible(host+"/","",{doNotTrack:"1"}),false);
assert.equal(eligible(host+"/","",{},false),false);
function fixture(url=host+"/",referrer="",nav=url){
 const scripts=[];const doc={referrer,getElementById:id=>scripts.find(s=>s.id===id),createElement:tag=>({tag}),head:{append:s=>scripts.push(s)}};
 const win={location:{href:url},navigator:{},performance:{getEntriesByType:()=>[{name:nav}]}};win.top=win;return {scripts,doc,win};
}
let f=fixture();assert.equal(installAnalytics(f.doc,f.win),true);assert.equal(f.scripts.length,1);assert.equal(f.scripts[0].src,"https://static.cloudflareinsights.com/beacon.min.js?token="+PUBLIC_ANALYTICS.token);assert.equal(f.scripts[0].referrerPolicy,"no-referrer");assert.equal(installAnalytics(f.doc,f.win),false);
f=fixture(host+"/","",host+"/?secret=synthetic");assert.equal(installAnalytics(f.doc,f.win),false);assert.equal(f.scripts.length,0);
f=fixture();assert.equal(installAnalytics(f.doc,f.win,{enabled:false,token:PUBLIC_ANALYTICS.token}),false);
for(const p of paths){const html=readFileSync(p==="/"?"index.html":p.slice(1)+"index.html","utf8");assert.equal((html.match(/\/assets\/js\/web-analytics\.mjs\?v=1/g)||[]).length,1);assert.doesNotMatch(html,/<form\b/i);}
for(const p of ["admin/index.html","contact/index.html","recognition/index.html","subscribe/email/index.html","privacy/index.html"]){assert.doesNotMatch(readFileSync(p,"utf8"),/web-analytics\.mjs|static\.cloudflareinsights\.com\/beacon/);}
assert.match(readFileSync("privacy/index.html","utf8"),/Global Privacy Control/);
console.log("PASS: analytics host/path/referrer allowlist, privacy signals, original navigation, no duplicate or sensitive-page beacon");
