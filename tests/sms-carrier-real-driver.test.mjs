import assert from "node:assert/strict";
import {createHmac,createHash} from "node:crypto";
import postgres from "../release/sms/node_modules/postgres/src/index.js";
import {createPostgresTransaction} from "../release/sms/postgres-driver-candidate.mjs";
import {createBoundedSuppressionHandler,createCarrierRecordFixture,EVENT_URL,EVENT_SCHEMA,INBOUND_EVENT} from "../release/sms/tollfree-event-candidate.mjs";
import {createRestrictedRoleQuery} from "../release/sms/role-query-candidate.mjs";
const mode="isolated-acceptance";
const driver=opts=>{
 assert.equal(opts.host,"127.0.0.1");assert.equal(opts.database,"hag_sms_readiness");assert.equal(opts.username,"hag_sms_inbound_login");assert.equal(opts.password,"fixture-only-not-production");
 return postgres({...opts,database:"hag_sms_carrier_review"});
};
const transaction=createPostgresTransaction({mode,lane:"inbound",host:"127.0.0.1",password:"fixture-only-not-production",driver});
const twilio={accountSid:"AC"+"a".repeat(32),serviceSid:"MG"+"b".repeat(32),number:"+18005550123",authToken:"c".repeat(32)};
const handler=createBoundedSuppressionHandler({mode,...twilio,recordStop:createCarrierRecordFixture({mode,transaction})});
const sid="SM"+"f".repeat(32),dest="+12025550141";
const event={id:"NO"+"e".repeat(32),type:INBOUND_EVENT,specversion:"1.0",dataschema:EVENT_SCHEMA,data:{eventName:INBOUND_EVENT,messageSid:sid,accountSid:twilio.accountSid,messagingServiceSid:twilio.serviceSid,to:twilio.number,from:dest,timestamp:"2026-01-01T00:00:00.000Z",optOutType:"STOP"}};
function request(e,valid=true){
 const body=JSON.stringify([e]),url=EVENT_URL+"?bodySHA256="+createHash("sha256").update(body).digest("hex");
 return new Request(url,{method:"POST",headers:{"content-type":"application/json","x-twilio-signature":valid?createHmac("sha1",twilio.authToken).update(url).digest("base64"):"bad"},body});
}
assert.equal((await handler(request(event,false))).status,403);
assert.equal((await handler(request(event))).status,200);
assert.equal((await handler(request(event))).status,200);
const webhook=createRestrictedRoleQuery({lane:"inbound",transaction,routing:"cycle"});
const result=await webhook("select hag_private.sms_inbound_event($1,$2,$3,$4,$5) as value",['SM'+sid.slice(2).toUpperCase(),dest,"stop",null,null]);
assert.equal(result.rows[0].value,true);
await assert.rejects(transaction(async q=>{await q("set local role hag_sms_inbound",[]);await q("select * from hag_private.sms_carrier_stop_evidence",[]);}));
assert.equal((await handler(request({...event,data:{...event.data,from:"+12025550142"}}))).status,503);
console.log("PASS: signed Event Streams HTTP through actual restricted PostgreSQL driver, cross-route duplicate and conflict hold; private reads denied");
