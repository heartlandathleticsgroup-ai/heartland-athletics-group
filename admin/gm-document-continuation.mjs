// Resume only the fixed, previously retained PDF. No upload transport.
import {EVENT,ID,BUCKET,PATH,PDF} from "./gm-document-acceptance.mjs?v=2";
export const DOCUMENT_CONTINUATION_RELEASED=false;
export async function runDocumentContinuation({control,rpc,download,allowed,report}){
 const valid=()=>{if(!allowed())throw Error("Session unavailable");};
 const check=(r,revision,state)=>{if(r?.ok!==true||r.id!==ID||r.path!==PATH||r.bucket!==BUCKET||r.revision!==revision||r.state!==state)throw Error("Unexpected retained file state");};
 const action=async(name,revision,extra={})=>{valid();const r=await rpc({p_action:name,p_event:EVENT,p_data:{id:ID,confirm:true,revision,...extra}});valid();return r;};
 let complete=false,closed=false,attempted=false;
 try{
  valid();attempted=true;const start=await control({p_action:"begin",p_data:{confirm:true}});valid();check(start,2,"ready");report("Retained PDF revision 2 confirmed; no new upload");
  check(await action("download",2),2,"ready");const file=await download(BUCKET,PATH);valid();
  const bytes=new TextEncoder().encode(PDF),actual=new Uint8Array(await file.arrayBuffer());valid();
  if(actual.length!==bytes.length||actual.some((v,i)=>v!==bytes[i]))throw Error("Downloaded bytes differ");
  report("Exact PDF download bytes match");
  check(await action("archive",2,{reason:"Synthetic acceptance continuation — archive"}),3,"archived");report("Audited archive confirmed");
  check(await action("restore",3,{reason:"Synthetic acceptance continuation — restore"}),4,"ready");report("Audited restore confirmed");complete=true;
 }finally{
  if(attempted&&allowed())try{const r=await control({p_action:"close",p_data:{confirm:true}});closed=r?.ok===true&&r.closed===true;}catch{}
  report(closed?"Continuation closed. Original evidence and PDF retained.":"Closure unconfirmed. Do not retry; authorization expires automatically.");
 }
 if(!complete||!closed)throw Error("Continuation incomplete");
 return {ok:true};
}
export function mountDocumentContinuation(host,{allowed,control,rpc,download}){
 if(!DOCUMENT_CONTINUATION_RELEASED)throw Error("Completed acceptance retired");
 const doc=host.ownerDocument,button=doc.createElement("button"),status=doc.createElement("pre");
 button.type="button";button.textContent="Continue retained PDF acceptance (one time)";status.setAttribute("role","status");status.style.whiteSpace="pre-wrap";
 let epoch=0,attempted=false;host.append(button,status);
 button.onclick=async()=>{if(button.disabled||attempted||!allowed()||!confirm("Continue the existing synthetic PDF download, archive and restore? No upload. Both libraries stay closed."))return;
 attempted=true;button.disabled=true;const n=++epoch;status.textContent="Continuing retained PDF acceptance…";
 const valid=()=>n===epoch&&allowed()&&host.isConnected;const report=s=>{if(valid())status.textContent+="\n"+s;};
 try{await runDocumentContinuation({control,rpc,download,allowed:valid,report});report("PASS — retained PDF continuation.");}catch{report("NOT ACCEPTED — stop and report result. Do not repeat.");}
 };return {clear(){epoch++;status.textContent="";button.disabled=attempted;}};
}
