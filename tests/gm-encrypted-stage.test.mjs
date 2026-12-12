import assert from "node:assert/strict";import {webcrypto} from "node:crypto";import {mkdtemp,mkdir,writeFile,readFile,rm} from "node:fs/promises";import {tmpdir} from "node:os";import {join} from "node:path";import {createEncryptedStage,ENCRYPTED_STAGING_RELEASED} from "../admin/gm-encrypted-stage.mjs";import {recoverStage} from "../scripts/gm-recover-stage.mjs";
assert.equal(ENCRYPTED_STAGING_RELEASED,false);
const root=await mkdtemp(join(tmpdir(),"hag-stage-fixture-")),archive=join(root,"archive"),dest=join(root,"recovered"),passphrase="synthetic staging password only",id="00000000-0000-4000-8000-000000000111",e="00000000-0000-4000-8000-000000000112",pdf=Buffer.from("%PDF-1.4\nSYNTHETIC STAGING ONLY"),t="2026-12-12T00:00:00Z";
const manifest={version:1,library:"tax",capturedAt:t,documents:[{id,event_id:e,category:"w9",bucket_id:"hag-gm-tax-private",object_path:e+"/"+id+".pdf",state:"ready",revision:2,byte_size:pdf.length}],audit:[{id:1,document_id:id,action:"reserve",recorded_at:t},{id:2,document_id:id,action:"finalize",recorded_at:t}]};
try{
 await mkdir(archive);
 const stage=await createEncryptedStage({library:"tax",passphrase,confirmation:passphrase,approved:true,crypto:webcrypto,destination:{writeNew:(n,b)=>writeFile(join(archive,n),b,{flag:"wx",mode:0o600})}});
 const first=stage.stage(id+".pdf",new Blob([pdf]));await assert.rejects(stage.stage(id+".pdf",new Blob([pdf])));await first;await assert.rejects(stage.stage(id+".pdf",new Blob([pdf])));await stage.complete({before:manifest,after:manifest,source:manifest});
 await assert.rejects(stage.complete({before:manifest,after:manifest,source:manifest}));
 assert(!(await readFile(join(archive,id+".enc"))).includes(pdf));assert(!(await readFile(join(archive,"complete.enc"))).includes(Buffer.from(id)));
 await assert.rejects(recoverStage({archive,destination:dest,passphrase:"incorrect synthetic password",approved:true}));
 const r=await recoverStage({archive,destination:dest,passphrase,approved:true});assert.equal(r.documents,1);assert.deepEqual(await readFile(join(dest,"source",id+".pdf")),pdf);
 await assert.rejects(recoverStage({archive,destination:dest,passphrase,approved:true}));
 const b=await readFile(join(archive,id+".enc"));b[20]^=1;await writeFile(join(archive,id+".enc"),b);await assert.rejects(recoverStage({archive,destination:join(root,"tampered"),passphrase,approved:true}));
 console.log("PASS: browser encrypted staging interoperable offline recovery, ciphertext only, wrong password, tamper and overwrite refusal");
}finally{await rm(root,{recursive:true,force:true});}
