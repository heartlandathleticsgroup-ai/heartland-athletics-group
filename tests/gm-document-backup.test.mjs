import assert from "node:assert/strict";
import {mkdtemp,mkdir,writeFile,readFile,rm,symlink,cp,link,readdir} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {createBackup,verifyBackup,rehearseBackup,reconcileCapture,compareBackupCopies} from "../scripts/gm-document-backup.mjs";
const root=await mkdtemp(join(tmpdir(),"hag-backup-synthetic-"));
const pass="synthetic-only passphrase 123456789";
const id="20270000-0000-4000-8000-0000000000a1",event="20270000-0000-4000-8000-000000000001";
const pdf=Buffer.from("%PDF-1.4\nSYNTHETIC BACKUP TEST ONLY\n%%EOF\n");
const timestamp="2026-12-11T00:00:00Z";
function fixture(library){return {version:1,library,capturedAt:timestamp,documents:[{id,event_id:event,category:library==="tax"?"w9":"other",bucket_id:library==="tax"?"hag-gm-tax-private":"hag-gm-documents-private",object_path:event+"/"+id+".pdf",state:"ready",revision:4,byte_size:pdf.length,title:"synthetic"}],audit:[{id:1,document_id:id,action:"reserve",recorded_at:timestamp},{id:2,document_id:id,action:"finalize",recorded_at:timestamp},{id:3,document_id:id,action:"archive",recorded_at:timestamp,old_revision:2,new_revision:3,reason:"synthetic"},{id:4,document_id:id,action:"restore",recorded_at:timestamp,old_revision:3,new_revision:4,reason:"synthetic"}]};}
try{
 for(const library of ["business","tax"]){
  const source=join(root,library),dest=join(root,library+"-sealed");await mkdir(source);await writeFile(join(source,"manifest.json"),JSON.stringify(fixture(library)));await writeFile(join(source,id+".pdf"),pdf);
  const expected={ok:true,library,documents:1,auditEntries:4,bytes:pdf.length};
  assert.deepEqual(await createBackup(source,dest,pass),expected);assert.deepEqual(await verifyBackup(dest,pass),expected);
  const restored=join(root,library+"-rehearsal");assert.deepEqual(await rehearseBackup(dest,restored,pass),expected);
  assert.deepEqual(await readFile(join(restored,id+".pdf")),pdf);assert.deepEqual(JSON.parse(await readFile(join(restored,"manifest.json"),"utf8")),fixture(library));await assert.rejects(rehearseBackup(dest,restored,pass));
  await assert.rejects(verifyBackup(dest,"incorrect password 123456"));await assert.rejects(createBackup(source,dest,pass));
  const second=join(root,library+"-second");await cp(dest,second,{recursive:true,errorOnExist:true,force:false});
  assert.deepEqual(await compareBackupCopies(dest,second,pass),{...expected,identicalEncryptedCopy:true});
  await assert.rejects(compareBackupCopies(dest,dest,pass));
  const hard=join(root,library+"-hardlinks");await mkdir(hard);for(const name of await readdir(dest))await link(join(dest,name),join(hard,name));await assert.rejects(compareBackupCopies(dest,hard,pass));
  const independentlySealed=join(root,library+"-different-seal");await createBackup(source,independentlySealed,pass);await assert.rejects(compareBackupCopies(dest,independentlySealed,pass));
  const encrypted=await readFile(join(dest,id+".enc"));assert(!encrypted.includes(pdf));encrypted[30]^=1;await writeFile(join(dest,id+".enc"),encrypted);await assert.rejects(verifyBackup(dest,pass));await assert.rejects(rehearseBackup(dest,join(root,library+"-tampered-rehearsal"),pass));
 }
 const capture=join(root,"capture"),before=join(root,"before"),after=join(root,"after");
 for(const dir of [capture,before,after])await mkdir(dir);
 const initial=fixture("business"),final=structuredClone(initial);
 final.capturedAt="2026-12-11T00:01:00Z";final.audit.push({id:5,document_id:id,action:"download-authorized",recorded_at:"2026-12-11T00:00:30Z"});
 await writeFile(join(before,"manifest.json"),JSON.stringify(initial));await writeFile(join(after,"manifest.json"),JSON.stringify(final));await writeFile(join(capture,"manifest.json"),JSON.stringify(final));await writeFile(join(capture,id+".pdf"),pdf);
 assert.deepEqual(await reconcileCapture(capture,before,after),{ok:true,library:"business",documents:1,auditEntries:5,additionalReadAuthorizations:1,bytes:pdf.length});
 const changed=structuredClone(final);changed.documents[0].title="changed during export";await writeFile(join(after,"manifest.json"),JSON.stringify(changed));await assert.rejects(reconcileCapture(capture,before,after));
 await writeFile(join(after,"manifest.json"),JSON.stringify(final));await writeFile(join(capture,"manifest.json"),JSON.stringify(initial));await assert.rejects(reconcileCapture(capture,before,after));
 const missing=structuredClone(final);missing.audit[0].recorded_at="2026-12-10T00:00:00Z";await writeFile(join(after,"manifest.json"),JSON.stringify(missing));await writeFile(join(capture,"manifest.json"),JSON.stringify(missing));await assert.rejects(reconcileCapture(capture,before,after));
 await writeFile(join(after,"manifest.json"),JSON.stringify(final));await writeFile(join(capture,"manifest.json"),JSON.stringify(final));await rm(join(capture,id+".pdf"));await assert.rejects(reconcileCapture(capture,before,after));await assert.rejects(reconcileCapture(capture,before,before));
 console.log("PASS: before/after complete metadata and append-only audit reconciliation; exact independent encrypted copy; refuse changed, missing and hard-linked records");
 const bad=join(root,"bad");await mkdir(bad);const m=fixture("business");m.documents[0].category="w9";await writeFile(join(bad,"manifest.json"),JSON.stringify(m));await writeFile(join(bad,id+".pdf"),pdf);await assert.rejects(createBackup(bad,join(root,"mixed"),pass));
 m.documents[0].category="other";m.documents[0].revision=99;await writeFile(join(bad,"manifest.json"),JSON.stringify(m));await assert.rejects(createBackup(bad,join(root,"revision"),pass));
 m.documents[0].revision=4;await writeFile(join(bad,"manifest.json"),JSON.stringify(m));await rm(join(bad,id+".pdf"));await symlink(join(root,"business",id+".pdf"),join(bad,id+".pdf"));await assert.rejects(createBackup(bad,join(root,"symlink"),pass));
 console.log("PASS: separate encrypted business/tax archives, authenticated byte recovery and isolated plaintext restoration, wrong password/tamper/mixed category/revision/symlink/overwrite refusal");
}finally{await rm(root,{recursive:true,force:true});}
