// Candidate, not mounted. No credential access, arbitrary path or release bypass.
// Host must supply an explicitly authorized local encrypted staging sink, fresh owner
// proof and existing scoped SDK transport. Incomplete staging is never a backup.
export const BACKUP_CAPTURE_RELEASED=false;
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const excluded=new Set(["20270000-0000-4000-8000-0000000000a1","20270000-0000-4000-8000-0000000000b1"]);
const canonical=v=>Array.isArray(v)?"["+v.map(canonical).join(",")+"]":v!==null&&typeof v==="object"?"{"+Object.keys(v).sort().map(k=>JSON.stringify(k)+":"+canonical(v[k])).join(",")+"}":JSON.stringify(v);
function check(m,library){
 const bucket=library==="tax"?"hag-gm-tax-private":"hag-gm-documents-private";
 if(m?.version!==1||m.library!==library||!Number.isFinite(Date.parse(m.capturedAt))||!Array.isArray(m.documents)||!Array.isArray(m.audit)||m.documents.length>(library==="tax"?20:60)||m.audit.length>20000)throw Error("Manifest unavailable");
 const ids=new Set();for(const d of m.documents){if(!UUID.test(d.id)||excluded.has(d.id)||ids.has(d.id)||!UUID.test(d.event_id)||d.bucket_id!==bucket||d.object_path!==d.event_id+"/"+d.id+".pdf"||!["ready","archived"].includes(d.state)||!Number.isSafeInteger(d.revision)||d.revision<2||!Number.isSafeInteger(d.byte_size)||d.byte_size<5||d.byte_size>5242880||(d.category==="w9")!==(library==="tax"))throw Error("Invalid manifest record");ids.add(d.id);}
 for(const a of m.audit)if(!ids.has(a.document_id)||!Number.isSafeInteger(a.id)||!Number.isFinite(Date.parse(a.recorded_at)))throw Error("Invalid audit");
 return m;
}
const documents=m=>[...m.documents].sort((a,b)=>a.id.localeCompare(b.id));
const audit=m=>[...m.audit].sort((a,b)=>a.id-b.id);
export async function stageAuthorizedCapture({library,confirm,allowed,manifest,rpc,download,sink}){
 if(confirm!==true||!["business","tax"].includes(library)||typeof sink?.stage!=="function"||typeof sink?.complete!=="function")throw Error("Explicit encrypted local staging required");
 const valid=()=>{if(!allowed())throw Error("Session unavailable");};
 valid();const before=check(await manifest({p_library:library,p_confirm:true}),library);valid();
 let bytes=0;
 for(const d of documents(before)){
  valid();const grant=await rpc({p_action:"download",p_event:d.event_id,p_data:{id:d.id,revision:d.revision,confirm:true}});valid();
  if(grant?.ok!==true||grant.id!==d.id||grant.bucket!==d.bucket_id||grant.path!==d.object_path||grant.revision!==d.revision||grant.state!==d.state)throw Error("File changed or not authorized");
  const blob=await download(d.bucket_id,d.object_path);valid();
  if(blob?.size!==d.byte_size||new TextDecoder().decode(await blob.slice(0,5).arrayBuffer())!=="%PDF-")throw Error("File content not confirmed");
  valid();await sink.stage(d.id+".pdf",blob);valid();bytes+=blob.size;
 }
 const after=check(await manifest({p_library:library,p_confirm:true}),library);valid();
 const old=audit(before),next=audit(after),added=next.slice(old.length);
 if(Date.parse(after.capturedAt)<Date.parse(before.capturedAt)||canonical(documents(before))!==canonical(documents(after))||canonical(old)!==canonical(next.slice(0,old.length))||added.some(a=>a.action!=="download-authorized"||Date.parse(a.recorded_at)<Date.parse(before.capturedAt)||Date.parse(a.recorded_at)>Date.parse(after.capturedAt)))throw Error("Capture changed; preserve incomplete staging");
 // Only now mark staging complete; the local offline reconcile/seal/compare/rehearse
 // workflow remains mandatory. No success claim about actual backup or DB restore.
 await sink.complete({before,after,source:after});valid();
 return {ok:true,library,documents:after.documents.length,auditEntries:after.audit.length,bytes,backupAccepted:false};
}
