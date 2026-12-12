// Dormant execution controller. No automatic retries, file upload, storage or credential handling.
// Only the future approved administrator transport can call the separately gated RPC.
import {selectionPreview} from "./gus-macker-migration-review.mjs?v=3";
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
