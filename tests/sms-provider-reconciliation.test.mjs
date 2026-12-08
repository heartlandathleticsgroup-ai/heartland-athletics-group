import assert from "node:assert/strict";
import {createReconciliationFixture,SMS_RECONCILIATION_UNLOCKED} from "../release/sms/provider-reconciliation-candidate.mjs";
const accountSid="AC"+"a".repeat(32),serviceSid="MG"+"b".repeat(32),number="+18005550123",providerSid="SM"+"c".repeat(32),destination="+12025550141";
const a={state:"accepted",providerSid,destination};
let body={sid:providerSid,account_sid:accountSid,messaging_service_sid:serviceSid,from:number,to:destination,status:"delivered",error_code:null},code=200,lookups=0,records=[],ok=true;
const opts={mode:"isolated-acceptance",accountSid,serviceSid,number,lookup:async req=>{lookups++;assert.equal(req.method,"GET");assert.equal(req.url,"https://api.twilio.com/2010-04-01/Accounts/"+accountSid+"/Messages/"+providerSid+".json");return {status:code,body}},record:async r=>{records.push(r);return ok}};
assert.equal(SMS_RECONCILIATION_UNLOCKED,false);assert.throws(()=>createReconciliationFixture({...opts,mode:"production"}));
const run=createReconciliationFixture(opts);
assert.equal(await run({...a,state:"held"}),"held");assert.equal(await run({...a,providerSid:null}),"held");assert.equal(lookups,0);
assert.equal(await run(a),"recorded");assert.deepEqual(records.at(-1),{messageSid:providerSid,destination,status:"delivered",errorCode:null});
const good={...body};
for(const changes of [{to:"+12025550142"},{sid:"SM"+"d".repeat(32)},{account_sid:"AC"+"d".repeat(32)},{messaging_service_sid:null},{from:destination},{status:"unknown"},{error_code:"bad"}]){body={...good,...changes};assert.equal(await run(a),"held");}
assert.equal(records.length,1);
body={...good,status:"failed",error_code:21610};assert.equal(await run(a),"recorded");assert.equal(records.at(-1).errorCode,"21610");
code=404;assert.equal(await run(a),"held");code=200;ok=false;assert.equal(await run(a),"held");
console.log("PASS: read-only known-SID reconciliation, binding mismatch, 21610 and ambiguous hold");
