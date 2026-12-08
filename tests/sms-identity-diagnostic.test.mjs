import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash} from "node:crypto";
import postgres from "../release/sms/node_modules/postgres/src/index.js";
import {runIdentityDiagnostic,validateHostedIdentityConfig,HOSTED_IDENTITY_PROBE_UNLOCKED} from "../release/sms/identity-only-diagnostic.mjs";
const mode=process.argv[2],fixture={host:"127.0.0.1",password:"fixture-only-not-production"};
const ca=await readFile(process.argv[3],"utf8");
const host="aws-0-us-east-2.pooler.supabase.com",config={host,ca,password:fixture.password};
const approved={host,caSha256:createHash("sha256").update(ca).digest("hex")};
assert.equal(HOSTED_IDENTITY_PROBE_UNLOCKED,false);
assert.equal(validateHostedIdentityConfig({lane:"inbound",config,approved}).valid,true);
for(const [c,a] of [
 [{...config,host:"aws-1-us-east-2.pooler.supabase.com"},approved],
 [{...config,ca:ca+"\n"},approved],
 [{...config,password:"short"},approved],
 [{...config,password:"a".repeat(20)+"\n"},approved],
 [{...config,ssl:false},approved],
 [{...config,host:host+"/"}, {...approved,host:host+"/"}],
 [{...config,ca:"-----BEGIN CERTIFICATE-----\ninvalid\n-----END CERTIFICATE-----\n"},{...approved,caSha256:createHash("sha256").update("-----BEGIN CERTIFICATE-----\ninvalid\n-----END CERTIFICATE-----\n").digest("hex")}]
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
  assert.equal(r.passed,true);assert.equal(r.readOnly,true);assert.equal(r.connectionClosed,true);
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
