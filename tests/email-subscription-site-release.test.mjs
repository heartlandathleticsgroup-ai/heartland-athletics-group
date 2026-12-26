import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {SIGNUP_RELEASE_ENABLED,SMS_RELEASE_ENABLED,SPORT_PREFERENCES_READY,sportEnvelope,createSportClient,showEmailSignupReceipt,referralInterests,SIGNUP_USAGE_UNTIL} from "../subscribe/signup.mjs";
import {PREFERENCE_RELEASE_ENABLED,SPORT_PREFERENCE_RELEASE_ENABLED,createPreferenceClient} from "../preferences/preferences.mjs";
assert.equal(SIGNUP_RELEASE_ENABLED,true);assert.equal(SPORT_PREFERENCES_READY,true);assert.equal(SMS_RELEASE_ENABLED,true);
assert.equal(PREFERENCE_RELEASE_ENABLED,true);assert.equal(SPORT_PREFERENCE_RELEASE_ENABLED,true);
const read=p=>readFileSync(p,"utf8");
assert.match(read("subscribe/email/index.html"),/id="sms-channel" disabled hidden/);assert.match(read("subscribe/email/index.html"),/id="signup-fields" disabled/);
assert.match(read("subscribe/email/index.html"),/form-action 'none'/);assert.match(read("subscribe/email/index.html"),/src="\.\.\/signup\.mjs\?v=join-1"/);
assert.match(read("subscribe/index.html"),/script-src 'none'/);assert.match(read("subscribe/index.html"),/Example only/);assert.match(read("subscribe/index.html"),/833\) 947-0815/);assert.ok(!/<form\b|<script\b/i.test(read("subscribe/index.html")));
for(const p of ["index.html","gus-macker/index.html"])assert.match(read(p),/href="\/subscribe\/email\/"/);
assert.equal(read("subscribe/consent.mjs"),read("preferences/consent.mjs"));
const id="00000000-0000-4000-8000-000000000001",off={enabled:false,destination:"",sports:[],updates:[],consent:false},email={enabled:true,destination:"fixture@example.com",sports:["basketball"],updates:["gus-macker"],consent:true};
const form={name:"Fixture",adult:true,email,sms:off};const payload=sportEnvelope(form,id,["basketball"]);
assert.throws(()=>sportEnvelope({...form,sms:{...off,enabled:true}},id,["basketball"]));assert.throws(()=>sportEnvelope({...form,adult:false},id,["basketball"]));
let sent=0;const call=createSportClient({mode:"release",request:async(url,opts)=>{assert.match(url,/hag-subscriptions$/);assert.equal(opts.credentials,"omit");assert.deepEqual(JSON.parse(opts.body),payload);sent++;return new Response(null,{status:202});}});
assert.equal(await call(payload),true);assert.equal(sent,1);
let redeemed=0;const pref=createPreferenceClient({mode:"release",request:async(url,opts)=>{assert.match(url,/hag-subscriptions\/unsubscribe$/);assert.equal(JSON.parse(opts.body).action,"unsubscribe");redeemed++;return new Response('{"ok":true}',{status:200,headers:{"Content-Type":"application/json"}});}});
assert.equal((await pref({action:"unsubscribe",token:"a".repeat(64)})).ok,true);assert.equal(redeemed,1);
console.log("PASS: scoped email release flags, static SMS evidence, consent, safe transport and standard unsubscribe; synthetic only.");

const receiptMarkup=read("subscribe/email/index.html");
assert.match(receiptMarkup,/id="email-signup-receipt" class="subscriber-success" hidden/);
assert.match(receiptMarkup,/Thank you for connecting with H\.A\.G\.!/);
assert.match(receiptMarkup,/No further action is needed/);
assert.match(receiptMarkup,/Check your inbox for your welcome email/);
const elements=Object.fromEntries(["email-signup-receipt","release-status","subscriber-form","email-signup-receipt-heading"].map(id=>[id,{hidden:id==="email-signup-receipt",focused:false,focus(){this.focused=true;}}]));
assert.equal(showEmailSignupReceipt({getElementById:id=>elements[id]}),true);
assert.equal(elements["subscriber-form"].hidden,true);
assert.equal(elements["release-status"].hidden,true);
assert.equal(elements["email-signup-receipt"].hidden,false);
assert.equal(elements["email-signup-receipt-heading"].focused,true);
assert.equal(showEmailSignupReceipt({getElementById:()=>null}),false);
assert.match(read("subscribe/signup.mjs"),/if\(!payload\.form\.sms\.enabled\)showEmailSignupReceipt\(doc\)/);
console.log("PASS: one-step email receipt, no extra action, generic privacy-preserving acknowledgment and unchanged SMS path.");

const catalog=[["basketball","Basketball"],["soccer","Soccer"]];
assert.deepEqual(referralInterests("?interest=gus-macker",catalog),{sports:["basketball"],updates:["gus-macker"]});
assert.deepEqual(referralInterests("?interest=enforcers",catalog),{sports:["basketball"],updates:["enforcers"]});
for(const query of ["","?interest=unknown","?interest=gus-macker&interest=enforcers","?interest=all-sports"])assert.equal(referralInterests(query,catalog),null);
assert.equal(referralInterests("?interest=gus-macker",[["soccer","Soccer"]]),null);
assert.equal(SIGNUP_USAGE_UNTIL,"2027-12-01T17:00:00Z");
assert.doesNotMatch(read("subscribe/signup.mjs"),/2026-12-08/);
assert.throws(()=>sportEnvelope({...form,email:{...email,consent:false}},id,["basketball"]));
console.log("PASS: referral interests never substitute for consent, browser deadline renewed.");

import {present,shortcuts,matrix} from "../subscribe/join.mjs";

{
const c={number:"+18339470815",command:"JOIN "+"ab".repeat(12),expiresMinutes:15};
const nodes={},el=id=>nodes[id]??={focus(){},removeAttribute(k){delete this[k]},getContext:()=>({fillRect(){},clearRect(){}})};
let copied,timer;
const doc={getElementById:el,addEventListener(){},removeEventListener(){},defaultView:{navigator:{userAgent:"iPhone",clipboard:{writeText(s){copied=s}}},setTimeout(fn){timer=fn}}};
assert.equal(shortcuts(c).href,"sms:"+c.number+"?body=JOIN%20"+"ab".repeat(12));
assert.equal(shortcuts(c).qr,"SMSTO:"+c.number+":"+c.command);
assert.equal(matrix(shortcuts(c).qr).length,33);
for(const extra of [{command:"YES"},{number:"+12175550123"},{expiresMinutes:16},{command:c.command+"&to=123"}])assert.throws(()=>shortcuts({...c,...extra}));
present(doc,c,Date.now()+900000);
assert.equal(el("join-open").href,"sms:"+c.number+"&body=JOIN%20"+"ab".repeat(12));
assert.equal(el("join-panel").hidden,false);
await el("join-copy").onclick();assert.equal(copied,c.command);
present(doc,c,Date.now()-1);
assert.equal(el("join-panel").hidden,true);
assert.equal(el("join-message").textContent,"");
assert.equal(el("join-open").href,undefined);

}
