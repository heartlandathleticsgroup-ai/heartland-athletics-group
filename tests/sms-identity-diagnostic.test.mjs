import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash} from "node:crypto";
import postgres from "../release/sms/node_modules/postgres/src/index.js";
import {runIdentityDiagnostic,validateHostedIdentityConfig,HOSTED_IDENTITY_PROBE_UNLOCKED} from "../release/sms/identity-only-diagnostic.mjs";
const mode=process.argv[2],fixture={host:"127.0.0.1",password:"fixture-only-not-production"};
const ca=await readFile(new URL("./sms-supabase-public-ca.crt",import.meta.url),"utf8");
const host="aws-1-us-east-2.pooler.supabase.com",url="postgresql://hag_sms_inbound_login.unrqbfngcgvqnytxbtgj:"+fixture.password+"@"+host+":6543/postgres",config={url,ca};
const approved={host,caSha256:createHash("sha256").update(ca).digest("hex")};
assert.equal(HOSTED_IDENTITY_PROBE_UNLOCKED,false);
assert.equal(validateHostedIdentityConfig({lane:"inbound",config,approved}).valid,true);
for(const [c,a] of [
 [{...config,url:url.replace(host,"aws-0-us-east-2.pooler.supabase.com")},approved],
 [{...config,ca:ca+"\n"},approved],
 [{...config,url:url.replace(fixture.password,"short")},approved],
 [{...config,url:url.replace(fixture.password,fixture.password+"%0A")},approved],
 [{...config,ssl:false},approved],
 [config,{...approved,host:host+"/"}],
 [config,{...approved,caSha256:"0".repeat(64)}]
])assert.throws(()=>validateHostedIdentityConfig({lane:"inbound",config:c,approved:a}),/Identity configuration rejected/);
let called=0;
await assert.rejects(runIdentityDiagnostic({mode:"hosted-review",lane:"inbound",driver:()=>{called++;throw Error("network forbidden");},config,approved}),/locked/);
await assert.rejects(runIdentityDiagnostic({mode:"isolated-acceptance",lane:"__proto__",driver:()=>{called++;},config:fixture}),/locked/);
assert.equal(called,0);
let statements=[],connections=0;
const driver=opts=>{connections++;assert.equal(opts.host,"127.0.0.1");assert.equal(opts.database,"hag_sms_catalog_review");assert.equal(opts.prepare,false);return postgres({...opts,debug:(_c,query)=>statements.push(query.trim().toLowerCase())});};
const run=lane=>runIdentityDiagnostic({mode:"isolated-acceptance",lane,driver,config:fixture});
if(mode==="pass"){
 for(const lane of ["inbound","receipts"]){
  statements=[];
  const r=await run(lane);
  assert.equal(r.passed,true);assert.equal(r.readOnly,true);assert.equal(r.connectionClosed,true);assert.equal(r.backendTls,false);
  assert.ok(statements.some(q=>q.includes('pg_catalog.pg_stat_ssl')&&q.includes('pg_backend_pid()')));
  assert.ok(statements.some(q=>q.startsWith("begin read only")),JSON.stringify(statements));
  assert.ok(statements.some(q=>q==="rollback"),JSON.stringify(statements));
  assert.ok(!statements.some(q=>q==="commit"||/^(insert|update|delete|alter|grant|revoke|create|drop)\b/.test(q)));
  assert.ok(!statements.some(q=>/select\s+hag_private\./.test(q)));
 }
 assert.equal(connections,2);
}else if(mode==="deny"){
 await assert.rejects(run("inbound"),/Identity diagnostic failed/);
 assert.equal(connections,1);
 assert.ok(statements.some(q=>q==="rollback"),JSON.stringify(statements));
}else if(mode==="locked"){
 await assert.rejects(run("inbound"),/Identity diagnostic failed/);
 assert.equal(connections,1);
}else throw Error("Unknown test mode");
console.log("PASS: identity diagnostic "+mode+"; strict config, no hosted execution, no business SQL");
