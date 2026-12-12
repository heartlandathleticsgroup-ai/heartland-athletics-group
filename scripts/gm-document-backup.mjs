// Offline only. Never connects to Supabase or reads application credentials.
// Source: explicitly exported manifest + files on an owner-controlled encrypted volume.
import {createCipheriv,createDecipheriv,randomBytes,scryptSync,createHash} from "node:crypto";
import {readFile,writeFile,mkdir,lstat,readdir,realpath} from "node:fs/promises";
import {join,resolve,dirname} from "node:path";
import {pathToFileURL} from "node:url";
const MAX=5242880,MAX_MANIFEST=4*1024*1024;
const UUID=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const magic=Buffer.from("HAGPDF1\0");
const hash=b=>createHash("sha256").update(b).digest("hex");
const fail=()=>{throw Error("Backup validation failed");};
function validateManifest(m){
 if(!m||m.version!==1||!["business","tax"].includes(m.library)||typeof m.capturedAt!=="string"||!Number.isFinite(Date.parse(m.capturedAt))||!Array.isArray(m.documents)||!Array.isArray(m.audit)||m.audit.length>20000)fail();
 const limit=m.library==="tax"?20:60,bucket=m.library==="tax"?"hag-gm-tax-private":"hag-gm-documents-private";
 if(m.documents.length>limit)fail();
 const ids=new Set();
 for(const d of m.documents){
  if(!d||!UUID.test(d.id)||!UUID.test(d.event_id)||ids.has(d.id)||d.bucket_id!==bucket||d.object_path!==d.event_id+"/"+d.id+".pdf"||!["ready","archived"].includes(d.state)||!Number.isSafeInteger(d.revision)||d.revision<2||!Number.isSafeInteger(d.byte_size)||d.byte_size<5||d.byte_size>MAX||!["invoice","sponsorship","contract","insurance","permit","receipt","other","w9"].includes(d.category)||(d.category==="w9")!==(m.library==="tax"))fail();
  ids.add(d.id);
 }
 // Preserve the complete exported metadata and audit objects, not just the projections above.
 const actions=new Set(["reserve","finalize","download-authorized","archive","restore"]);
 const auditIds=new Set();
 for(const a of m.audit){
  if(!a||!ids.has(a.document_id)||!actions.has(a.action)||!Number.isSafeInteger(a.id)||a.id<1||auditIds.has(a.id)||typeof a.recorded_at!=="string"||!Number.isFinite(Date.parse(a.recorded_at)))fail();
  auditIds.add(a.id);
  if(["archive","restore"].includes(a.action)&&(!Number.isSafeInteger(a.old_revision)||a.new_revision!==a.old_revision+1||typeof a.reason!=="string"||!a.reason.trim()))fail();
 }
 for(const d of m.documents){const a=m.audit.filter(a=>a.document_id===d.id).sort((a,b)=>a.id-b.id);if(a[0]?.action!=="reserve"||a[1]?.action!=="finalize"||a.filter(x=>x.action==="reserve").length!==1||a.filter(x=>x.action==="finalize").length!==1)fail();let rev=2,state="ready";for(const x of a.slice(2)){if(x.action==="archive"||x.action==="restore"){if(x.old_revision!==rev||x.new_revision!==rev+1||x.action==="archive"&&state!=="ready"||x.action==="restore"&&state!=="archived")fail();rev++;state=x.action==="archive"?"archived":"ready";}}if(rev!==d.revision||state!==d.state)fail();}
 return m;
}
async function safeFile(dir,name,max){
 if(!/^(manifest\.json|manifest\.enc|header\.json|[a-f0-9-]{36}\.(pdf|enc))$/.test(name))fail();
 const p=join(dir,name),st=await lstat(p);if(!st.isFile()||st.isSymbolicLink()||st.size>max)fail();
 if(dirname(await realpath(p))!==await realpath(dir))fail();
 return readFile(p);
}
async function exactNames(dir,expected){const names=(await readdir(dir)).sort();if(names.join("\n")!==[...expected].sort().join("\n"))fail();}
function derive(pass,salt){if(typeof pass!=="string"||pass.length<16||pass.length>1024)fail();return scryptSync(pass,salt,32,{N:131072,r:8,p:1,maxmem:256*1024*1024});}
function seal(key,b,label){const iv=randomBytes(12),c=createCipheriv("aes-256-gcm",key,iv);c.setAAD(Buffer.from(label));return Buffer.concat([magic,iv,c.update(b),c.final(),c.getAuthTag()]);}
function open(key,b,label){if(b.length<36||!b.subarray(0,8).equals(magic))fail();const d=createDecipheriv("aes-256-gcm",key,b.subarray(8,20));d.setAAD(Buffer.from(label));d.setAuthTag(b.subarray(-16));return Buffer.concat([d.update(b.subarray(20,-16)),d.final()]);}
function pdf(b,d){if(b.length!==d.byte_size||b.subarray(0,5).toString()!=="%PDF-")fail();}
async function directory(dir){const s=await lstat(dir);if(!s.isDirectory()||s.isSymbolicLink())fail();return realpath(dir);}
export async function createBackup(source,destination,pass){
 const root=await directory(source),dest=resolve(destination);
 if(dest===root||dest.startsWith(root+"/"))fail();
 const raw=await safeFile(root,"manifest.json",MAX_MANIFEST),manifest=validateManifest(JSON.parse(raw.toString("utf8")));
 await exactNames(root,["manifest.json",...manifest.documents.map(d=>d.id+".pdf")]);
 const salt=randomBytes(32),key=derive(pass,salt),entries=[];
 // Never overwrite an existing backup; interrupted output lacks authenticated manifest.
 await mkdir(dest,{mode:0o700});
 try{
  for(const d of manifest.documents){const b=await safeFile(root,d.id+".pdf",MAX);pdf(b,d);const label="pdf:"+d.id;await writeFile(join(dest,d.id+".enc"),seal(key,b,label),{flag:"wx",mode:0o600});entries.push({id:d.id,sha256:hash(b)});b.fill(0);}
  const payload=Buffer.from(JSON.stringify({manifest,entries}));
  if(payload.length>MAX_MANIFEST)fail();
  await writeFile(join(dest,"header.json"),JSON.stringify({format:"hag-pdf-v1",salt:salt.toString("hex")}),{flag:"wx",mode:0o600});
  await writeFile(join(dest,"manifest.enc"),seal(key,payload,"manifest"),{flag:"wx",mode:0o600});
  payload.fill(0);
 }finally{key.fill(0);raw.fill(0);}
 // Reopen every encrypted file and verify the entire archive before claiming success.
 return verifyBackup(dest,pass);
}
async function readArchive(archive,pass,receiver=null){
 const root=await directory(archive),header=JSON.parse((await safeFile(root,"header.json",1024)).toString("utf8"));
 if(header?.format!=="hag-pdf-v1"||!(/^[a-f0-9]{64}$/).test(header.salt))fail();
 const key=derive(pass,Buffer.from(header.salt,"hex"));
 try{
  const b=open(key,await safeFile(root,"manifest.enc",MAX_MANIFEST+36),"manifest");
  const payload=JSON.parse(b.toString("utf8"));b.fill(0);
  const m=validateManifest(payload.manifest);
  if(!Array.isArray(payload.entries)||payload.entries.length!==m.documents.length)fail();
  await exactNames(root,["header.json","manifest.enc",...m.documents.map(d=>d.id+".enc")]);
  let bytes=0;
  for(let i=0;i<m.documents.length;i++){const d=m.documents[i],entry=payload.entries[i];if(entry?.id!==d.id||!(/^[a-f0-9]{64}$/).test(entry.sha256))fail();const data=open(key,await safeFile(root,d.id+".enc",MAX+36),"pdf:"+d.id);try{pdf(data,d);if(hash(data)!==entry.sha256)fail();if(receiver)await receiver.file(d,data);bytes+=data.length;}finally{data.fill(0);}}
  if(receiver)await receiver.manifest(m);
  return {ok:true,library:m.library,documents:m.documents.length,auditEntries:m.audit.length,bytes};
 }finally{key.fill(0);}
}
export async function verifyBackup(archive,pass){return readArchive(archive,pass);}
// Local recovery rehearsal only. Never restores into Supabase or overwrites anything.
// Caller must choose an approved encrypted volume. Validate before creating output.
export async function rehearseBackup(archive,destination,pass){
 const root=await directory(archive),dest=resolve(destination);
 if(dest===root||dest.startsWith(root+"/"))fail();
 await verifyBackup(root,pass);
 await mkdir(dest,{mode:0o700});
 return readArchive(root,pass,{
  file:async(d,b)=>{const p=join(dest,d.id+".pdf");await writeFile(p,b,{flag:"wx",mode:0o600});const copy=await safeFile(dest,d.id+".pdf",MAX);try{if(!copy.equals(b))fail();}finally{copy.fill(0);}},
  manifest:async m=>{const b=Buffer.from(JSON.stringify(m));await writeFile(join(dest,"manifest.json"),b,{flag:"wx",mode:0o600});const check=await safeFile(dest,"manifest.json",MAX_MANIFEST);try{if(!check.equals(b))fail();}finally{b.fill(0);check.fill(0);}await exactNames(dest,["manifest.json",...m.documents.map(d=>d.id+".pdf")]);}
 });
}
// Compare separately authorized before/after inventory snapshots to the local export.
// Neither snapshot is authenticated by this utility: the owner must obtain them
// through an approved consistent export path. No hosted connection or mutation.
function canonical(v){
 if(Array.isArray(v))return "["+v.map(canonical).join(",")+"]";
 if(v!==null&&typeof v==="object")return "{"+Object.keys(v).sort().map(k=>JSON.stringify(k)+":"+canonical(v[k])).join(",")+"}";
 return JSON.stringify(v);
}
const sortedDocuments=m=>[...m.documents].sort((a,b)=>a.id.localeCompare(b.id));
const sortedAudit=m=>[...m.audit].sort((a,b)=>a.id-b.id);
function sameSnapshot(a,b){
 return a.library===b.library&&canonical(sortedDocuments(a))===canonical(sortedDocuments(b))&&canonical(sortedAudit(a))===canonical(sortedAudit(b));
}
export async function reconcileCapture(source,beforeDirectory,afterDirectory){
 const root=await directory(source),beforeRoot=await directory(beforeDirectory),afterRoot=await directory(afterDirectory);
 if(new Set([root,beforeRoot,afterRoot]).size!==3)fail();
 const get=async dir=>validateManifest(JSON.parse((await safeFile(dir,"manifest.json",MAX_MANIFEST)).toString("utf8")));
 const before=await get(beforeRoot),after=await get(afterRoot),capture=await get(root);
 if(before.library!==after.library||Date.parse(before.capturedAt)>Date.parse(after.capturedAt)||Date.parse(capture.capturedAt)!==Date.parse(after.capturedAt))fail();
 if(canonical(sortedDocuments(before))!==canonical(sortedDocuments(after))||!sameSnapshot(capture,after))fail();
 const prev=sortedAudit(before),next=sortedAudit(after);
 // Authorized file reads may append download authorizations while capturing.
 // All original rows must remain identical. No archive/restore/reserve/finalize.
 if(next.length<prev.length||canonical(next.slice(0,prev.length))!==canonical(prev))fail();
 const added=next.slice(prev.length);
 for(const a of added)if(a.action!=="download-authorized"||Date.parse(a.recorded_at)<Date.parse(before.capturedAt)||Date.parse(a.recorded_at)>Date.parse(after.capturedAt))fail();
 await exactNames(root,["manifest.json",...capture.documents.map(d=>d.id+".pdf")]);
 let bytes=0;
 for(const d of capture.documents){const b=await safeFile(root,d.id+".pdf",MAX);try{pdf(b,d);bytes+=b.length;}finally{b.fill(0);}}
 // Re-read metadata after reading the files to detect ordinary local changes.
 if(!sameSnapshot(capture,await get(root))||!sameSnapshot(before,await get(beforeRoot))||!sameSnapshot(after,await get(afterRoot)))fail();
 return {ok:true,library:capture.library,documents:capture.documents.length,auditEntries:capture.audit.length,additionalReadAuthorizations:added.length,bytes};
}
// A matching encrypted copy is not proof of a separate physical device.
// The owner must choose independently controlled storage and protect key custody.
export async function compareBackupCopies(first,second,pass){
 const a=await directory(first),b=await directory(second);if(a===b)fail();
 const summary=await verifyBackup(a,pass),other=await verifyBackup(b,pass);
 if(canonical(summary)!==canonical(other))fail();
 const names=await readdir(a);await exactNames(b,names);
 for(const n of names){
  const max=n==="header.json"?1024:n==="manifest.enc"?MAX_MANIFEST+36:MAX+36;
  const left=await safeFile(a,n,max),right=await safeFile(b,n,max);
  if(!left.equals(right))fail();
  // Reject hard-linked aliases; separate directory names alone are not independent copies.
  const l=await lstat(join(a,n)),r=await lstat(join(b,n));if(l.dev===r.dev&&l.ino===r.ino)fail();
 }
 return {...summary,identicalEncryptedCopy:true};
}
export async function secret(prompt){
 if(!process.stdin.isTTY||!process.stdout.isTTY)throw Error("Interactive terminal required");
 process.stdout.write(prompt);process.stdin.setRawMode(true);process.stdin.resume();process.stdin.setEncoding("utf8");
 return new Promise((resolve,reject)=>{let value="";const stop=()=>{process.stdin.off("data",on);process.stdin.setRawMode(false);process.stdin.pause();process.stdout.write("\n");};
 const on=chunk=>{for(const c of chunk){if(c==="\u0003"){stop();reject(Error("Cancelled"));return;}if(c==="\r"||c==="\n"){stop();resolve(value);return;}if(c==="\u007f"||c==="\b"){value=value.slice(0,-1);continue;}if(c>=" "&&value.length<1024)value+=c;}};process.stdin.on("data",on);});
}
async function cli(){
 const [mode,...args]=process.argv.slice(2);
 if(mode==="reconcile"&&args.length===3){console.log(JSON.stringify(await reconcileCapture(args[0],args[1],args[2])));return;}
 if(!(((mode==="seal"||mode==="rehearse"||mode==="compare")&&args.length===2)||(mode==="verify"&&args.length===1)))throw Error("Usage: reconcile SOURCE BEFORE AFTER, seal SOURCE NEW_ARCHIVE, verify ARCHIVE, compare ARCHIVE SECOND_COPY, or rehearse ARCHIVE NEW_ENCRYPTED_LOCAL_DIRECTORY");
 const pass=await secret("Backup passphrase (not echoed, 16+ characters): ");
 if(mode==="seal"&&pass!==await secret("Confirm backup passphrase: "))throw Error("Passphrases do not match");
 if(mode==="rehearse"&&await secret("Recovery writes confidential plaintext to your chosen encrypted local volume. Type RESTORE to confirm: ")!=="RESTORE")throw Error("Cancelled");
 const result=mode==="seal"?await createBackup(args[0],args[1],pass):mode==="rehearse"?await rehearseBackup(args[0],args[1],pass):mode==="compare"?await compareBackupCopies(args[0],args[1],pass):await verifyBackup(args[0],pass);
 console.log(JSON.stringify(result));
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url)cli().catch(()=>{console.error("Backup operation not confirmed. Preserve source files and inspect locally; no retry or overwrite.");process.exitCode=1;});
