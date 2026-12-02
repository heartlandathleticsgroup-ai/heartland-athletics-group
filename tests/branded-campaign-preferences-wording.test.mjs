import assert from "node:assert/strict";
import {Buffer} from "node:buffer";
import {encodeBrandedCampaign} from "../release/gmail/runtime/branded-campaign-mime.mjs";
const site="https://heartlandathleticsgroup.com/preferences/";
const manage=site+"#manage:"+"a".repeat(64),unsubscribe=site+"#unsubscribe:"+"b".repeat(64);
const m={fixtureOnly:true,destination:"recipient@example.invalid",subject:"Test",body:"Announcement\n\nHeartland Athletics Group LLC\n123 Example Street, Example City\nManage preferences: "+manage+"\nIf your management link expires, request a fresh link at "+site+".\nUnsubscribe: "+unsubscribe+"\nQuestions: info@heartlandathleticsgroup.com"};
const raw=Buffer.from(encodeBrandedCampaign(m,"00000000-0000-4000-8000-000000000001"),"base64url").toString("utf8");
const parts=[...raw.matchAll(/Content-Transfer-Encoding: base64\r\n\r\n([A-Za-z0-9+/=\r\n]+)\r\n--/g)].map(x=>Buffer.from(x[1],"base64").toString("utf8"));
assert.equal(parts.length,2);
assert.ok(parts[0].includes("If your preferences link expires, request a new one here: "+site));
assert.ok(parts[1].includes('If your preferences link expires, <a href="'+site+'">request a new one here</a>.'));
for(const p of parts){assert.ok(p.includes(manage));assert.ok(p.includes(unsubscribe));assert.ok(!p.includes("If your management link expires"));}
assert.throws(()=>encodeBrandedCampaign({...m,body:m.body.replace(manage,site)},"00000000-0000-4000-8000-000000000001"));
console.log("PASS: both MIME alternatives use new wording; management/unsubscribe URLs unchanged; strict prepared footer validation retained");
