// Restricted single synthetic PDF acceptance. No arbitrary file picker or path.
export const DOCUMENT_ACCEPTANCE_RELEASED=false;
export const EVENT="20270000-0000-4000-8000-000000000001",ID="20270000-0000-4000-8000-0000000000a1",BUCKET="hag-gm-documents-private",PATH=EVENT+"/"+ID+".pdf";
export const PDF="%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n5 0 obj\n<< /Length 79 >>\nstream\nBT /F1 16 Tf 48 740 Td (HAG SYNTHETIC STORAGE ACCEPTANCE - NO REAL DATA) Tj ET\nendstream\nendobj\nxref\n0 6\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \n0000000241 00000 n \n0000000311 00000 n \ntrailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n439\n%%EOF\n";
export async function runSyntheticDocumentAcceptance({control,rpc,upload,download,allowed,report}){
 const valid=()=>{if(!allowed())throw Error("Session unavailable");};
 const action=async(name,data)=>{valid();const r=await rpc({p_action:name,p_event:EVENT,p_data:{id:ID,confirm:true,...data}});valid();if(r?.ok!==true||r.id!==ID||r.path!==PATH||r.bucket!==BUCKET||!Number.isSafeInteger(r.revision))throw Error("Unexpected document state");return r;};
 const bytes=new TextEncoder().encode(PDF);
 let began=false,complete=false,closed=false;
 try{
  valid();const denial=await control({p_action:"tax-denial",p_data:{confirm:true}});valid();
  if(denial?.ok!==true||denial.denied!==true)throw Error("Tax denial unverified");report("Ordinary W-9 reservation denied");
  const start=await control({p_action:"begin",p_data:{confirm:true}});began=true;
  if(start?.ok!==true||start.id!==ID||start.path!==PATH||start.bucket!==BUCKET||start.revision!==1||start.state!=="pending")throw Error("Unexpected reservation");
  report("Reserved fixed synthetic file");
  valid();await upload(BUCKET,PATH,new Blob([bytes],{type:"application/pdf"}));valid();
  let r=await action("finalize",{revision:1});if(r.state!=="ready"||r.revision!==2)throw Error("Finalization failed");report("Uploaded and finalized");
  r=await action("download",{revision:2});const file=await download(BUCKET,PATH);valid();
  const actual=new Uint8Array(await file.arrayBuffer());valid();
  if(actual.length!==bytes.length||actual.some((v,i)=>v!==bytes[i]))throw Error("Downloaded bytes differ");
  report("Exact PDF download bytes match");
  r=await action("archive",{revision:2,reason:"Synthetic acceptance — archive"});if(r.state!=="archived"||r.revision!==3)throw Error("Archive failed");report("Audited archive confirmed");
  r=await action("restore",{revision:3,reason:"Synthetic acceptance — restore"});if(r.state!=="ready"||r.revision!==4)throw Error("Restore failed");report("Audited restore confirmed");complete=true;
 }finally{
  // Even an ambiguous begin response may have committed. Close when the owner session still exists.
  if(allowed())try{const r=await control({p_action:"close",p_data:{confirm:true}});closed=r?.ok===true&&r.closed===true;}catch{}
  report(closed?"Acceptance lease closed. Synthetic file retained.":"Lease closure unconfirmed; do not retry. It expires automatically.");
 }
 if(!began||!complete||!closed)throw Error("Acceptance incomplete");
 return {ok:true};
}
export function mountDocumentAcceptance(host,{allowed,control,rpc,upload,download}){
 if(!DOCUMENT_ACCEPTANCE_RELEASED)throw Error("Completed acceptance retired");
 const doc=host.ownerDocument,button=doc.createElement("button"),status=doc.createElement("pre");
 button.type="button";button.textContent="Run one-time synthetic PDF acceptance";status.setAttribute("role","status");status.style.whiteSpace="pre-wrap";let epoch=0;
 host.append(button,status);button.onclick=async()=>{if(button.disabled||!allowed()||!confirm("Run a one-time synthetic PDF upload, exact download, archive and restore? No real documents; both libraries remain closed."))return;const n=++epoch;button.disabled=true;status.textContent="Running synthetic acceptance…";const valid=()=>n===epoch&&allowed()&&host.isConnected;const report=s=>{if(valid())status.textContent+="\n"+s;};
 try{await runSyntheticDocumentAcceptance({control,rpc,upload,download,allowed:valid,report});report("PASS — synthetic business PDF workflow. W-9 denial confirmed; positive custodian and non-owner hosted tests still pending.");}catch{report("NOT ACCEPTED — stop and review recorded state. Do not repeat.");}
 finally{if(n===epoch)button.disabled=false;}
 };return {clear(){epoch++;status.textContent="";button.disabled=false;}};
}
