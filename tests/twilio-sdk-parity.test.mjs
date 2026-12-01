import assert from "node:assert/strict";
import {createRequire} from "node:module";
import {resolve} from "node:path";
import {validateExactForm} from "../release/gmail/runtime/twilio-signature.mjs";
import {TWILIO_INBOUND} from "../release/gmail/runtime/twilio-webhook.mjs";
import {STATUS_URL} from "../release/gmail/runtime/twilio-status-candidate.mjs";
const require=createRequire(resolve(process.argv[2],"package.json")),sdk=require("twilio");
assert.equal(require("twilio/package.json").version,"6.3.1");
const authToken="0123456789abcdef".repeat(2);
for(const [url,fields] of [[TWILIO_INBOUND,{AccountSid:"AC"+"a".repeat(32),MessagingServiceSid:"MG"+"b".repeat(32),MessageSid:"SM"+"c".repeat(32),From:"+12025550123",To:"+18005550123",Body:" JOIN abcdef0123456789abcdef01 "}],[STATUS_URL,{AccountSid:"AC"+"a".repeat(32),MessageSid:"SM"+"c".repeat(32),MessageStatus:"undelivered",ErrorCode:"21610",To:"+12025550123",From:"+18005550123"}],[TWILIO_INBOUND,{Body:"Unicode café 🏀 & + %",Extra:"a=b"}]]){
 const params=new URLSearchParams(fields),signature=sdk.getExpectedTwilioSignature(authToken,url,fields);
 assert.equal(sdk.validateRequest(authToken,signature,url,fields),true);
 assert.equal(validateExactForm({url,params,authToken,signature}),true);
 const altered=new URLSearchParams(params);altered.set("Extra","tampered");
 assert.equal(sdk.validateRequest(authToken,signature,url,Object.fromEntries(altered)),false);
 assert.equal(validateExactForm({url,params:altered,authToken,signature}),false);
}
console.log("PASS: official Twilio Node SDK 6.3.1 parity for canonical inbound/status forms, whitespace, Unicode and tampering");
