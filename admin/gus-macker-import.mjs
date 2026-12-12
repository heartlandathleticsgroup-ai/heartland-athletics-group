// Dormant execution controller. No automatic retries, file upload, storage or credential handling.
// Only the future approved administrator transport can call the separately gated RPC.
import {selectionPreview} from "./gus-macker-migration-review.mjs?v=4";
const types=["sponsors","invoices","payments","budget"];
export const IMPORT_CONFIRMATION="IMPORT APPROVED FINANCIAL RECORDS";
export function buildImportRequest(event,snapshot,pkg,approved,batchId){
 if(typeof batchId!=="string"||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(batchId)||!(approved instanceof Set)||approved.size<1||approved.size>50)throw Error("Invalid import selection");
 const totals=selectionPreview(event,snapshot,pkg,approved);
 const records=Object.fromEntries(types.map(t=>[t,pkg.rows[t].filter(r=>approved.has(r.id))]));
 if(Object.values(records).flat().length!==approved.size)throw Error("Selection mismatch");
 return JSON.parse(JSON.stringify({batch_id:batchId,baseline:snapshot,records,expected_totals:totals}));
}
const sameTotals=(a,b)=>a&&b&&Object.keys(a).length===Object.keys(b).length&&Object.keys(b).every(k=>a[k]===b[k]);
export function createImportController({event,allowed,transport,request,releaseEnabled=false}){
 // Caller must supply a private immutable reviewed request, never embedded actions from a file.
 const frozen=JSON.parse(JSON.stringify(request));let prepared=null,attempted=false;
 const permitted=()=>releaseEnabled===true&&allowed();
 const call=async(action,data)=>{if(!permitted())throw Error("Import unavailable");const response=await transport({p_action:action,p_event:event,p_data:data});if(!permitted())throw Error("Import session changed");return response;};
 const verify=(r,state)=>{if(r?.ok!==true||r.state!==state||r.batch_id!==frozen.batch_id||!/^[a-f0-9]{64}$/.test(r.request_hash)||r.record_count!==Object.values(frozen.records).flat().length||!sameTotals(r.totals,frozen.expected_totals))throw Error("Unverified import response");return r;};
 return {
  async prepare(){if(attempted)throw Error("Recover existing attempt first");prepared=null;prepared=verify(await call("prepare",frozen),"prepared");return {...prepared};},
  async commit({confirmation,authorizedHash}){if(attempted||!prepared||confirmation!==IMPORT_CONFIRMATION||authorizedHash!==prepared.request_hash)throw Error("Explicit authorization required");attempted=true;
   try{const r=verify(await call("commit",{...frozen,confirmation}),"committed");if(r.request_hash!==prepared.request_hash)throw Error();return {state:"committed",receipt:r};}catch{return {state:"unknown",batch_id:frozen.batch_id};}},
  async recover(){const r=await call("status",{batch_id:frozen.batch_id});if(r?.ok!==true)throw Error("Recovery unavailable");if(r.state==="not-committed")return {state:"not-committed",requiresFreshReview:true};const receipt=verify(r.receipt,"committed");if(!prepared||receipt.request_hash!==prepared.request_hash)throw Error("Receipt digest mismatch");return {state:"committed",receipt};}
 };
}

// Recovery across a reload uses only a separately retained batch ID, digest and reviewed totals;
// no source records are transmitted. A missing receipt is not permission to retry.
export async function recoverImportReceipt({event,allowed,transport,releaseEnabled=false,batchId,requestHash,recordCount,expectedTotals}){
 if(releaseEnabled!==true||!allowed()||typeof batchId!=="string"||!/^[0-9a-f-]{36}$/.test(batchId)||!/^[a-f0-9]{64}$/.test(requestHash)||!Number.isInteger(recordCount)||recordCount<1||recordCount>50)throw Error("Recovery unavailable");
 const r=await transport({p_action:"status",p_event:event,p_data:{batch_id:batchId}});
 if(!allowed()||r?.ok!==true)throw Error("Recovery unavailable");
 if(r.state==="not-committed")return {state:"not-committed",requiresFreshReview:true};
 const x=r.receipt;
 if(r.state!=="committed"||x?.ok!==true||x.state!=="committed"||x.batch_id!==batchId||x.request_hash!==requestHash||x.record_count!==recordCount||!sameTotals(x.totals,expectedTotals))throw Error("Receipt reconciliation failed");
 return {state:"committed",receipt:x};
}

// UI adapter: never mounts execution controls unless a later reviewed release enables them.
// Recovery references contain totals and IDs only; no source data is persisted.
export function mountImportExecution(host,{event,allowed,transport,releaseEnabled=false,readSelection,readSnapshot,onCommitted}){
 const doc=host.ownerDocument,el=(tag,text)=>{const n=doc.createElement(tag);if(text!==undefined)n.textContent=text;return n;};
 if(releaseEnabled!==true){host.append(el("p","Financial import execution is disabled. Review only."));return {clear(){}};}
 let controller=null,reference=null,epoch=0,busy=false,attempted=false;
 const status=el("p","Review selected records before preparing an import.");status.setAttribute("role","status");
 const prepare=el("button","Validate selected import"),commit=el("button","Execute authorized import"),recover=el("button","Check import receipt");
 for(const b of [prepare,commit,recover])b.type="button";
 const phrase=el("input");phrase.setAttribute("aria-label","Explicit import confirmation");phrase.placeholder=IMPORT_CONFIRMATION;
 const hash=el("input");hash.setAttribute("aria-label","Separately authorized request digest");hash.placeholder="Authorized SHA-256 digest";
 const ref=el("textarea");ref.setAttribute("aria-label","Import recovery reference");ref.placeholder="Retain this reference privately before execution; paste it here to recover.";
 const help=el("p","Validation sends selected records and the reviewed ledger snapshot to the protected server. A separate owner authorization is required. Retain the recovery reference before executing; no automatic retry or local storage.");
 host.append(el("h5","Controlled import execution"),help,prepare,phrase,hash,commit,ref,recover,status);
 const permitted=()=>host.isConnected&&allowed()===true;
 const sync=()=>{prepare.disabled=busy||attempted||!permitted();commit.disabled=busy||attempted||!reference||!controller||phrase.value!==IMPORT_CONFIRMATION||hash.value!==reference.requestHash||!permitted();recover.disabled=busy||!permitted();};
 const clear=()=>{epoch++;controller=null;reference=null;attempted=false;busy=false;phrase.value="";hash.value="";ref.value="";status.textContent="Execution review cleared.";sync();};
 const run=async fn=>{if(busy||!permitted())return;const n=++epoch;busy=true;sync();try{await fn(()=>n===epoch&&permitted());}catch{if(n===epoch&&permitted())status.textContent="Request refused or unavailable. Do not retry an uncertain import; check the receipt.";}finally{if(n===epoch&&permitted()){busy=false;sync();}}};
 prepare.addEventListener("click",()=>void run(async current=>{controller=null;reference=null;ref.value="";phrase.value="";hash.value="";const sel=readSelection();const fresh=await readSnapshot();if(!current())return;
 const req=buildImportRequest(event,sel.snapshot,sel.pkg,sel.approved,crypto.randomUUID());
 // Server compares the exact reviewed baseline; a changed fresh snapshot is rejected.
 if(JSON.stringify(fresh)!==JSON.stringify(sel.snapshot))throw Error("Ledger changed");
 const c=createImportController({event,allowed:permitted,transport,request:req,releaseEnabled:true});const p=await c.prepare();if(!current())return;controller=c;
 reference={batchId:p.batch_id,requestHash:p.request_hash,recordCount:p.record_count,expectedTotals:p.totals};ref.value=JSON.stringify(reference);status.textContent="Validated. Obtain separate authorization for this exact digest and retain the recovery reference."; }));
 phrase.addEventListener("input",sync);hash.addEventListener("input",sync);
 commit.addEventListener("click",()=>void run(async current=>{if(!controller||!reference||phrase.value!==IMPORT_CONFIRMATION||hash.value!==reference.requestHash||attempted)return;attempted=true;const r=await controller.commit({confirmation:phrase.value,authorizedHash:hash.value});if(!current())return;status.textContent=r.state==="committed"?"Import committed and receipt verified. Refresh ledger before any further action.":"Outcome uncertain. Check the durable receipt; do not retry.";if(r.state==="committed")onCommitted?.();}));
 recover.addEventListener("click",()=>void run(async current=>{const v=JSON.parse(ref.value);const r=await recoverImportReceipt({event,allowed:current,transport,releaseEnabled:true,batchId:v.batchId,requestHash:v.requestHash,recordCount:v.recordCount,expectedTotals:v.expectedTotals});if(!current())return;attempted=true;status.textContent=r.state==="committed"?"Committed receipt verified. Refresh ledger.":"No committed receipt found. Fresh review and authorization required; never retry automatically.";if(r.state==="committed")onCommitted?.();}));
 sync();return {clear};
}

// Recovery from a new browser session does not require the original private file.
export function mountImportReceiptLookup(host,{event,allowed,transport,releaseEnabled=false}){
 if(releaseEnabled!==true)return {clear(){}};
 const doc=host.ownerDocument,el=(tag,text)=>{const n=doc.createElement(tag);if(text!==undefined)n.textContent=text;return n;};
 const input=el("textarea");input.setAttribute("aria-label","Retained import recovery reference");input.placeholder="Paste retained batch ID, digest, count and totals";
 const button=el("button","Recover prior import receipt");button.type="button";
 const status=el("p","Receipt lookup does not create records.");status.setAttribute("role","status");host.append(el("h5","Recover interrupted import"),input,button,status);
 let epoch=0;const active=()=>host.isConnected&&allowed()===true;
 const clear=()=>{epoch++;input.value="";status.textContent="Receipt lookup cleared.";button.disabled=false;};
 button.addEventListener("click",async()=>{if(!active()||button.disabled)return;const n=++epoch;button.disabled=true;try{
 if(input.value.length>4096)throw Error("Invalid recovery reference");const v=JSON.parse(input.value),r=await recoverImportReceipt({event,allowed:()=>active()&&n===epoch,transport,releaseEnabled:true,batchId:v.batchId,requestHash:v.requestHash,recordCount:v.recordCount,expectedTotals:v.expectedTotals});
 if(active()&&n===epoch)status.textContent=r.state==="committed"?"Committed receipt verified. Load / refresh event records.":"No committed receipt found. Do not retry; fresh review and authorization required.";
 }catch{if(active()&&n===epoch)status.textContent="Receipt lookup refused or unavailable.";}finally{if(active()&&n===epoch)button.disabled=false;}});
 return {clear};
}
