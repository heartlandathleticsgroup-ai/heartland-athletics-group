import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {answerQuestion} from "../assets/js/assistant-engine.mjs";
import {SMS_RELEASE_ENABLED} from "../subscribe/signup.mjs";
import {SMS_FIXED_INTAKE_RELEASED} from "../subscribe/sms-intake.mjs";
assert.equal(SMS_RELEASE_ENABLED,false);
assert.equal(SMS_FIXED_INTAKE_RELEASED,false);
for(const q of ["How do I get SMS updates?","Can I get SMS alerts for Gus Macker?","Do the Enforcers have text notifications?","How do I get a JOIN code?"]){
 const r=answerQuestion(q);assert.equal(r.id,"subscribe");assert.match(r.answer,/SMS enrollment is not available/);assert.match(r.answer,/Do not send an enrollment code or phone number/);assert.ok(r.links.some(x=>x[1]==="/subscribe/email/"));
}
for(const q of ["How do I stop SMS?","How do I stop text messages?","Can I UNSTOP?"]){
 const r=answerQuestion(q);assert.equal(r.id,"preferences");assert.match(r.answer,/START or UNSTOP alone does not restore marketing consent/);
}
const html=readFileSync("subscribe/email/index.html","utf8");
assert.match(html,/id="sms-channel" disabled hidden/);assert.match(html,/toll-free SMS number is approved/);assert.match(html,/text enrollment remains closed/);
assert.match(readFileSync("admin/index.html","utf8"),/Public enrollment and automated sending remain disabled/);
console.log("PASS: accurate SMS readiness copy, gated public controls, topic routing and STOP/re-consent explanation");
