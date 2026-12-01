// Real Deno/Postgres TLS in disposable schema only. No hosted I/O.
import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import postgres from "npm:postgres@3.4.9";
import {createHostedDispatchDiagnostic,DISPATCH_DIAGNOSTIC_UNLOCKED} from "../release/gmail/dispatch-diagnostic/index.mjs";
import {createDiagnosticFixture,DIAGNOSTIC_URL,SECRET_NAMES,CHECK} from "../release/gmail/dispatch-diagnostic/core.mjs";
assert.equal(DISPATCH_DIAGNOSTIC_UNLOCKED,false);
const poison=new Proxy({}, {get(){throw Error("Locked handler inspected request");}});
assert.deepEqual(await (await createHostedDispatchDiagnostic()(poison)).json(),{outcome:"disabled"});
// Explicit loopback only: synthetic password and official-hostname fixture
// certificate. Never pass a hosted credential to this test.
const port=Number(Deno.env.get("HAG_TEST_PORT"));
assert.ok(Number.isSafeInteger(port)&&port>0&&port<65536);
const ca=await Deno.readTextFile(Deno.env.get("HAG_TEST_CA")),wrongCa=await Deno.readTextFile(Deno.env.get("HAG_TEST_WRONG_CA"));
const host="aws-1-us-east-2.pooler.supabase.com",db="hag_dispatch_qa",login="hag_gmail_dispatch_login",password="fixture-only-existing-dispatch-password";
const url="postgresql://"+login+".unrqbfngcgvqnytxbtgj:"+password+"@"+host+":6543/postgres";
const proof="0123456789abcdef".repeat(4),now=Date.now(),approval={digest:createHash("sha256").update(proof).digest("hex"),notBefore:now-1000,expires:now+120000};
const request=()=>new Request(DIAGNOSTIC_URL,{method:"POST",headers:{"content-type":"application/octet-stream"},body:proof});
let count=0,closed=0;
function local(options,wrongHost=false){
 assert.equal(options.host,host);assert.equal(options.ssl.servername,host);assert.equal(options.ssl.rejectUnauthorized,true);
 assert.equal(options.username,login+".unrqbfngcgvqnytxbtgj");
 count++;
 const sql=postgres({...options,host:"127.0.0.1",port,database:db,username:login,ssl:{...options.ssl,servername:wrongHost?"wrong.invalid":host}});
 return {begin:fn=>sql.begin(tx=>fn({unsafe:q=>tx.unsafe(q===CHECK?q.replace("current_database()='postgres'","current_database()='"+db+"'"):q)})),end:async o=>{await sql.end(o);closed++;}};
}
const run=async({pem=ca,wrongHost=false,credential=url}={})=>{
 const reads=[];
 const fn=createDiagnosticFixture({mode:"isolated-acceptance",approval,read:name=>{reads.push(name);return name===SECRET_NAMES[0]?credential:pem;},postgres:o=>local(o,wrongHost)});
 const res=await fn(request());
 assert.deepEqual(reads,SECRET_NAMES);
 return {status:res.status,body:await res.json()};
};
assert.deepEqual(await run(),{status:200,body:{outcome:"accepted"}});
assert.deepEqual(await run({pem:wrongCa}),{status:503,body:{outcome:"unavailable"}});
assert.deepEqual(await run({wrongHost:true}),{status:503,body:{outcome:"unavailable"}});
assert.deepEqual(await run({credential:url.replace(password,"wrong-fixture-password")}),{status:503,body:{outcome:"unavailable"}});
assert.equal(count,4);assert.equal(closed,4);
console.log("PASS: real disposable Deno dispatch diagnostic TLS, wrong CA/hostname/password denied, exact read-only role/ACL and connection cleanup");
