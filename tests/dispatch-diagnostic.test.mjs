import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {createDiagnosticFixture,DIAGNOSTIC_URL,SECRET_NAMES,CHECK} from "../release/gmail/dispatch-diagnostic/core.mjs";
const proof="0123456789abcdef".repeat(4),now=1796126400000,approval={digest:createHash("sha256").update(proof).digest("hex"),notBefore:now-1000,expires:now+60000};
const ca="-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----\n";
const url="postgresql://hag_gmail_dispatch_login.unrqbfngcgvqnytxbtgj:fixture-only-password@aws-1-us-east-2.pooler.supabase.com:6543/postgres";
const req=(body=proof,options={})=>new Request(DIAGNOSTIC_URL,{method:"POST",headers:{"content-type":"application/octet-stream"},body,...options});
let reads=[],connections=0,closed=0,statements=[];
function postgres(options){
 connections++;
 assert.equal(options.host,"aws-1-us-east-2.pooler.supabase.com");assert.equal(options.port,6543);
 assert.equal(options.username,"hag_gmail_dispatch_login.unrqbfngcgvqnytxbtgj");
 assert.equal(options.ssl.ca,ca);assert.equal(options.ssl.rejectUnauthorized,true);assert.equal(options.ssl.servername,options.host);
 assert.equal(options.max,1);assert.equal(options.prepare,false);assert.equal(options.debug,false);
 return {begin:async fn=>fn({unsafe:async q=>{statements.push(q);return [{ok:true}];}}),end:async o=>{assert.equal(o.timeout,1);closed++;}};
}
const read=name=>{reads.push(name);assert.ok(SECRET_NAMES.includes(name));return name===SECRET_NAMES[0]?url:ca;};
const make=(extras={})=>createDiagnosticFixture({mode:"isolated-acceptance",approval,read,postgres,clock:()=>now,...extras});
const poison=new Proxy({}, {get(){throw Error("Request inspected");}});
assert.equal((await make({mode:"approved-runtime"})(poison)).status,503);
assert.equal((await make({approval:null})(poison)).status,503);
assert.equal((await make({approval:{...approval,expires:now-1}})(poison)).status,503);
assert.equal((await make({approval:{...approval,expires:now+181000}})(poison)).status,503);
assert.equal(reads.length,0);
const handler=make();
for(const invalid of [req("0".repeat(64)),req(proof+"0"),req(proof.slice(1)),req(proof,{headers:{origin:"https://heartlandathleticsgroup.com","content-type":"application/octet-stream"}}),req(proof,{headers:{"content-type":"application/json"}}),new Request(DIAGNOSTIC_URL),new Request(DIAGNOSTIC_URL+"?secret=no",{method:"POST",headers:{"content-type":"application/octet-stream"},body:proof}),new Request("https://invalid.example/functions/v1/hag-gmail-dispatch-diagnostic",{method:"POST",headers:{"content-type":"application/octet-stream"},body:proof})]){
 assert.equal((await handler(invalid)).status,403);
}
assert.equal(reads.length,0);assert.equal(connections,0);
const results=await Promise.all([handler(req()),handler(req())]);
assert.deepEqual(results.map(x=>x.status).sort(),[200,409]);
const accepted=results.find(x=>x.status===200);
assert.deepEqual(await accepted.json(),{outcome:"accepted"});
assert.equal(accepted.headers.get("cache-control"),"no-store");
assert.deepEqual(reads,SECRET_NAMES);assert.equal(connections,1);assert.equal(closed,1);
assert.deepEqual(statements,["SET TRANSACTION READ ONLY","SET LOCAL statement_timeout = '3000ms'","SET LOCAL lock_timeout = '1000ms'","SET LOCAL idle_in_transaction_session_timeout = '5000ms'","SET LOCAL ROLE hag_gmail_dispatch","select pg_try_advisory_xact_lock(721344,28) as ok",CHECK]);
assert.equal((await handler(req())).status,409);
const wrong=make({read:name=>name===SECRET_NAMES[0]?url.replace("aws-1-","aws-2-"):ca});
assert.equal((await wrong(req())).status,503);assert.equal(connections,1);
const broken=make({postgres:()=>({begin:async()=>{throw Error(url);},end:async()=>{closed++;}})});
const rejected=await broken(req());assert.equal(rejected.status,503);assert.deepEqual(await rejected.json(),{outcome:"unavailable"});assert.equal(closed,2);
const noClose=make({postgres:()=>({begin:async()=>[{ok:true}],end:async()=>{throw Error(url);}})});
assert.equal((await noClose(req())).status,503);
console.log("PASS: diagnostic route and proof/expiry, no secrets before authorization, fixed read-only SQL, one isolate admission, cleanup and redacted outcomes");
