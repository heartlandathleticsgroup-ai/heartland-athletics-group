import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {normalizeUSPhone} from "../subscribe/us-phone.mjs";
import {selectionPayload} from "../subscribe/sport-contract.mjs";
for(const s of ["2175550123","(217) 555-0123","217-555-0123","+1 (217) 555-0123","12175550123"])assert.equal(normalizeUSPhone(s),"+12175550123");
for(const s of ["4165550123","+14165550123","2425550123","8765550123","442079460123","+442079460123","8335550123","217555012","21755501234","2171550123","2175550123 ext 5","++12175550123","5555550123",""])assert.equal(normalizeUSPhone(s),null,s);
const off={enabled:false,destination:"",sports:[],updates:[],consent:false},form={name:"Synthetic",adult:true,email:off,sms:{enabled:true,destination:"2175550123",sports:["basketball"],updates:["general"],consent:true}};
assert.equal(selectionPayload(form).sms.destination,"+12175550123");
assert.equal(selectionPayload({...form,sms:{...form.sms,destination:"4165550123"}}).sms.destination,"+14165550123");
assert.throws(()=>selectionPayload({...form,sms:{...form.sms,destination:"2425550123"}}),/10-digit U.S./);
assert.throws(()=>selectionPayload({...form,sms:{...form.sms,consent:false}}));
const read=p=>readFileSync(new URL("../"+p,import.meta.url),"utf8");
assert.match(read("subscribe/signup.mjs"),/SMS_RELEASE_ENABLED=true/);
assert.match(read("subscribe/email/index.html"),/id="sms-channel" disabled hidden/);
for(const path of ["subscribe/index.html","subscribe/sms/index.html"])assert.match(read(path),/10-digit U\.S\. or Canadian mobile number/);
assert.match(read("subscribe/email/index.html"),/10-digit U\.S\. mobile number with area code/);
console.log("PASS: national-format phone entry, canonical +1 output, non-US/ambiguous prefixes denied, consent and release lock preserved");

import {signupHours} from "../subscribe/signup.mjs";
assert.match(read("subscribe/signup.mjs"),/smsEnabled:SMS_RELEASE_ENABLED&&rows\.smsAvailable/);
for(const [state,iso,ok] of [["IL","26T14:59",false],["IL","26T15:00",true],["IL","27T00:39",true],["IL","27T00:40",false],["TX","27T17:59",false],["TX","27T18:00",true]])
 assert.equal(signupHours({state,zone:"America/Chicago"},Date.parse("2026-12-"+iso+":00Z")),ok);
