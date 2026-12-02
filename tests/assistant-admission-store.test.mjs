import assert from "node:assert/strict";
import {admitOnce,initAdmission,canonicalIp,clientDigest,createEdgeAdmission,AssistantAdmission,WINDOW_MS,REPLAY_MS,CLIENT_CAP,GLOBAL_CAP} from "../release/assistant/admission-store.mjs";
import {readFileSync} from "node:fs";
const digest=n=>n.toString(16).padStart(64,"0");
function exercise(storage){
 initAdmission(storage);
 const t=Date.now();
 const attempt=(token,client,at=t)=>admitOnce(storage,{tokenDigest:digest(token),clientDigest:digest(client)},at);
 assert.equal(attempt(1,1),true);
 assert.equal(attempt(1,2),false); // replay across clients
 for(let i=2;i<=CLIENT_CAP;i++)assert.equal(attempt(i,1),true);
 assert.equal(attempt(100,1,t+WINDOW_MS-1),false);
 assert.equal(attempt(100,1,t+WINDOW_MS),true);
 assert.equal(attempt(1,2,t+WINDOW_MS),false);
 for(let i=0;i<GLOBAL_CAP-1;i++)assert.equal(attempt(200+i,200+i,t+WINDOW_MS),true);
 assert.equal(attempt(999,999,t+WINDOW_MS),false);
 assert.equal(attempt(999,999,t+2*WINDOW_MS),true);
 assert.equal(attempt(1,2,t+REPLAY_MS),true); // expired digest; provider must still reject expired challenge
 assert.equal(admitOnce(storage,{tokenDigest:"bad",clientDigest:digest(1)},t),false);
}
function mockStorage(){
 let rows=new Map(),alarm=null;
 return {transactionSync:f=>{const snapshot=new Map(rows);try{return f()}catch(e){rows=snapshot;throw e}},getAlarm:async()=>alarm,setAlarm:async t=>{alarm=t},sql:{exec(q,...p){
  let out=[];
  if(q.startsWith("create ")){}
  else if(q.startsWith("delete "))for(const [k,v] of rows){if(v.admitted<=p[0])rows.delete(k)}
  else if(q.startsWith("select token"))out=rows.has(p[0])?[{token:p[0]}]:[];
  else if(q.includes("count(*)"))out=[{n:[...rows.values()].filter(v=>q.includes("client=?")?v.client===p[0]&&v.admitted>p[1]:v.admitted>p[0]).length}];
  else if(q.includes("min(admitted)"))out=[{oldest:rows.size?Math.min(...[...rows.values()].map(v=>v.admitted)):null}];
  else if(q.startsWith("insert ")){assert.ok(!rows.has(p[0]));rows.set(p[0],{client:p[1],admitted:p[2]})}
  else throw Error(q);
  return {toArray:()=>out};
 }}};
}
exercise(mockStorage());
let sqlite;
try{sqlite=await import("node:sqlite")}catch(e){if(e.code!=="ERR_UNKNOWN_BUILTIN_MODULE")throw e}
if(sqlite){
 const db=new sqlite.DatabaseSync(":memory:");
 const storage={transactionSync:f=>{db.exec("BEGIN IMMEDIATE");try{const value=f();db.exec("COMMIT");return value}catch(e){db.exec("ROLLBACK");throw e}},sql:{exec(q,...p){const stmt=db.prepare(q);return {toArray:()=>q.startsWith("select")?stmt.all(...p):[] ,...(!q.startsWith("select")?(stmt.run(...p),{}):{})}}}};
 exercise(storage);db.close();console.log("PASS: actual SQLite constraints and transactions");
}
assert.equal(canonicalIp("192.0.2.1"),"192.0.2.1");
assert.equal(canonicalIp("192.0.2.999"),null);
assert.equal(canonicalIp("192.0.2.1, 192.0.2.2"),null);
assert.equal(canonicalIp("2001:0DB8:0:0:0:0:0:1"),"2001:db8::1");
assert.equal(canonicalIp("::ffff:192.0.2.1"),"192.0.2.1");
const secret="synthetic-hmac-key-".repeat(3),client=await clientDigest("192.0.2.1",secret);
assert.equal(client,await clientDigest("::ffff:192.0.2.1",secret));
assert.notEqual(client,await clientDigest("192.0.2.1",secret+"2"));
assert.equal(await clientDigest("192.0.2.1","short"),null);
const storage=mockStorage(),obj=new AssistantAdmission({storage});
const binding={idFromName:n=>n,get:()=>({fetch:(url,opts)=>obj.fetch(new Request(url,opts))})};
const edge=createEdgeAdmission({binding,hmacSecret:secret,directEdgeVerified:true});
const req={cf:{colo:"ORD"},headers:new Headers({"cf-connecting-ip":"192.0.2.1","x-forwarded-for":"192.0.2.99"})};
assert.equal(await edge({request:req,tokenDigest:digest(1)}),true);
assert.equal(await edge({request:req,tokenDigest:digest(1)}),false);
assert.equal(await createEdgeAdmission({binding,hmacSecret:secret})({request:req,tokenDigest:digest(2)}),false);
assert.equal(await edge({request:{headers:req.headers},tokenDigest:digest(2)}),false);
req.headers.set("cf-worker","another.example");
assert.equal(await edge({request:req,tokenDigest:digest(2)}),false);
assert.ok(await storage.getAlarm());
assert.equal((await obj.fetch(new Request("https://admission.internal/admit",{method:"POST",body:"x".repeat(513)}))).status,503);
await obj.alarm();
assert.doesNotMatch(readFileSync("release/assistant/worker.mjs","utf8"),/admission-store|public-admission/);
console.log("PASS: durable admission candidate, cross-client replay, rolling limits, expiry, keyed identity, fail-closed trusted edge and internal-only binding");
