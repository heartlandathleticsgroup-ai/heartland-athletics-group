import assert from "node:assert/strict";
import {emailReleaseConfig,deliveryWindow,createEmailRelease,EMAIL_USAGE_UNTIL} from "../release/gmail/email-only-release.mjs";
const expiry=Date.parse(EMAIL_USAGE_UNTIL);
assert.equal(deliveryWindow(expiry-1),true);assert.equal(deliveryWindow(expiry),false);
const flags={HAG_GMAIL_SEND_ENABLED:"false",HAG_PREFERENCES_ENABLED:"false",HAG_SPORT_PREFERENCES_ENABLED:"false",HAG_GMAIL_RUNTIME_STATE:"approved-runtime",HAG_GMAIL_OAUTH_ENABLED:"true"};
let now=expiry-1,reads=[];
const cfg=emailReleaseConfig(n=>{reads.push(n);return flags[n]},()=>now);
assert.equal(cfg.send,true);assert.equal(cfg.sportPreferences,true);assert.equal(cfg.smsIntake,undefined);assert.ok(!reads.some(n=>/SMS|TWILIO|CAMPAIGN/.test(n)));
assert.equal(cfg.deliveryWindow(),true);now=expiry;assert.equal(cfg.deliveryWindow(),false);
for(const n of ["HAG_GMAIL_SEND_ENABLED","HAG_PREFERENCES_ENABLED","HAG_SPORT_PREFERENCES_ENABLED"]){assert.throws(()=>emailReleaseConfig(k=>({...flags,[n]:"true"})[k]));}
for(const kind of ["worker","preferences"]){
 const slug=kind==="worker"?"hag-gmail-worker":"hag-subscriptions";
 const handler=createEmailRelease({kind,postgres:()=>{throw Error("DB not permitted")},read:()=>{throw Error("Env not permitted")},fetcher:()=>{throw Error("Network not permitted")}});
 const req=new Request("https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/"+slug);
 const r=await handler(req);assert.equal(r.status,503);assert.deepEqual(await r.json(),{ok:false,disabled:true});
 if(kind==="worker"){const q=await handler(new Request(req.url,{method:"POST",body:"{}"}));assert.equal(q.status,503);}
}
assert.throws(()=>createEmailRelease({kind:"control"}));
console.log("PASS: email-only release configuration preserves existing control flags, closes delivery window, keeps SMS unconfigured and rejects unsigned probes.");
