import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash} from "node:crypto";
const manifest=JSON.parse(await readFile(new URL("../release/sms/rollback-v6-source-manifest.json",import.meta.url),"utf8"));
assert.deepEqual(manifest.functions.map(x=>x.slug).sort(),["hag-twilio-inbound","hag-twilio-status"]);
const expected='export const SMS_DEPLOYMENT_UNLOCKED=false;\nexport function handler(_request){\n return new Response(null,{status:503,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});\n}\n';
for(const f of manifest.functions){
 assert.equal(f.version,6);assert.equal(f.verify_jwt,true);assert.equal(f.import_map,false);assert.equal(f.entrypoint,"index.ts");assert.match(f.artifact_sha256,/^[a-f0-9]{64}$/);
 assert.deepEqual(f.files.map(x=>x.name).sort(),["index.ts","locked.mjs"]);
 assert.equal(f.files.find(x=>x.name==="index.ts").content,'import {handler} from "./locked.mjs";\nDeno.serve(handler);\n');
 const source=f.files.find(x=>x.name==="locked.mjs").content;
 assert.equal(source,expected);
 // Import only the exact reviewed literal source; never execute arbitrary manifest code.
 const m=await import("data:text/javascript;base64,"+Buffer.from(source).toString("base64"));
 assert.equal(m.SMS_DEPLOYMENT_UNLOCKED,false);
 for(const method of ["GET","POST","OPTIONS"]){
  const req=new Request("https://invalid.example/"+f.slug,{method,...(method==="POST"?{body:"Body=STOP",headers:{"x-twilio-signature":"synthetic"}}:{})});
  const r=m.handler(req);
  assert.equal(r.status,503);assert.equal(r.headers.get("cache-control"),"no-store");assert.equal(await r.text(),"");
 }
}
console.log("PASS: exact v6 rollback source, JWT metadata and fail-closed handlers; no network or deployment");
