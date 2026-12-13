// Restricted acceptance only. Fixed synthetic test bytes; no real W-9 input.
export const TAX_TEST_RELEASED=false;
export const E="20270000-0000-4000-8000-000000000001",D="20270000-0000-4000-8000-0000000000b1",B="hag-gm-tax-private",P=E+"/"+D+".pdf",PDF="%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n5 0 obj\n<< /Length 84 >>\nstream\nBT /F1 16 Tf 48 740 Td (SYNTHETIC TAX STORAGE TEST - NOT A W-9 - NO TAX DATA) Tj ET\nendstream\nendobj\nxref\n0 6\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \n0000000241 00000 n \n0000000311 00000 n \ntrailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n444\n%%EOF\n";
export async function runTaxTest({control,rpc,upload,download,allowed,report}){
 const valid=()=>{if(!allowed())throw Error("Session unavailable");};
 const check=(r,revision,state)=>{if(r?.ok!==true||r.id!==D||r.bucket!==B||r.path!==P||r.revision!==revision||r.state!==state)throw Error("Unexpected test state");};
 const act=async(name,revision,extra={})=>{valid();const r=await rpc({p_action:name,p_event:E,p_data:{id:D,revision,confirm:true,...extra}});valid();return r;};
 let attempted=false,complete=false,closed=false;
 try{valid();attempted=true;const start=await control({p_action:"begin",p_data:{confirm:true}});valid();check(start,1,"pending");if(start.missingCustodyDenied!==true)throw Error("Missing custody denial unverified");report("Missing test custody denied; isolated link reserved");
 const bytes=new TextEncoder().encode(PDF);await upload(B,P,new Blob([bytes],{type:"application/pdf"}));valid();check(await act("finalize",1),2,"ready");report("Synthetic tax PDF uploaded and finalized");
 check(await act("download",2),2,"ready");const file=await download(B,P);valid();const actual=new Uint8Array(await file.arrayBuffer());valid();if(actual.length!==bytes.length||actual.some((v,i)=>v!==bytes[i]))throw Error("Byte mismatch");report("Exact tax PDF bytes match");
 check(await act("archive",2,{reason:"Synthetic tax acceptance archive"}),3,"archived");check(await act("restore",3,{reason:"Synthetic tax acceptance restore"}),4,"ready");report("Audited archive and restoration confirmed");
 check(await act("download",4),4,"ready");const r=await control({p_action:"revoke",p_data:{confirm:true}});valid();if(r?.ok!==true||r.revoked!==true||r.denied!==true)throw Error("Revocation unverified");report("Test custody revoked; database access denied");
 let refused=false;try{await download(B,P);}catch(err){const status=String(err?.statusCode??err?.status??"");refused=["400","403","404"].includes(status);}valid();if(!refused)throw Error("Provider refusal not observed");report("Provider request refused after revocation; exact authorization reason requires log verification");complete=true;
 }finally{if(attempted&&allowed())try{const r=await control({p_action:"close",p_data:{confirm:true}});closed=r?.ok===true&&r.closed===true;}catch{}report(closed?"Test closed; synthetic tax evidence retained.":"Closure unconfirmed; do not retry. Lease expires automatically.");}
 if(!complete||!closed)throw Error("Tax acceptance incomplete");return {ok:true};
}
export function readinessSummary(r){
 if(r?.ok!==true||r.librariesClosed!==true||![r.businessDocuments,r.taxDocuments,r.pendingDocuments].every(n=>Number.isSafeInteger(n)&&n>=0))return "Backup readiness unavailable.";
 return ["Business bucket: "+(r.businessBucketReady===true?"ready":"unverified"),"Tax bucket: "+(r.taxBucketReady===true?"ready":"unverified"),"Business records: "+r.businessDocuments,"Tax records: "+r.taxDocuments,"Pending records (including synthetic): "+r.pendingDocuments,"Backup status: NOT ACCEPTED — actual authorized export, separate encrypted database backup, independent copy and recovery rehearsal required.","No files or credentials exported by this check."].join("\n");
}
// No new lease, no new upload and no mutation. This proves a fresh request
// after closure only; the earlier revocation result remains independently logged.
export async function probeClosedTaxDownload({control,download,allowed}){
 if(!allowed())throw Error("Session unavailable");
 const r=await control({p_action:"readiness",p_data:{}});
 if(!allowed()||r?.ok!==true||r.librariesClosed!==true||r.taxTestStarted!==true||r.taxTestClosed!==true)throw Error("Closed test evidence required");
 try{await download(B,P);}catch(err){if(!allowed())throw Error("Session unavailable");const status=String(err?.statusCode??err?.status??"");if(["400","403","404"].includes(status))return {ok:true,refused:true};throw Error("Provider refusal not verified");}
 throw Error("Unexpected download success; stop");
}
export function mountTaxAndBackup(host,{control,rpc,upload,download,allowed}){
 if(!TAX_TEST_RELEASED)throw Error("Completed acceptance retired");
 const doc=host.ownerDocument,run=doc.createElement("button"),ready=doc.createElement("button"),status=doc.createElement("pre"),backup=doc.createElement("pre");
 run.type=ready.type="button";run.textContent="Run one-time synthetic tax PDF acceptance";ready.textContent="Review document backup readiness";status.setAttribute("role","status");backup.setAttribute("role","status");let epoch=0,attempted=false;
 const probe=doc.createElement("button"),probeStatus=doc.createElement("pre");probe.type="button";probe.textContent="Verify closed tax file access (no new test lease)";probeStatus.setAttribute("role","status");let probed=false;
 host.append(ready,backup,run,status,probe,probeStatus);
 probe.onclick=async()=>{if(!allowed()||probed||probe.disabled)return;probed=true;probe.disabled=true;const n=epoch;const valid=()=>n===epoch&&allowed();probeStatus.textContent="Checking fresh provider refusal…";try{await probeClosedTaxDownload({control,download,allowed:valid});if(valid())probeStatus.textContent="Fresh provider refusal observed — verify exact hosted authorization reason. No new lease.";}catch{if(valid())probeStatus.textContent="NOT VERIFIED — stop and report. No test lease reopened.";}};
 ready.onclick=async()=>{if(!allowed()||ready.disabled)return;const n=epoch;ready.disabled=true;try{const r=await control({p_action:"readiness",p_data:{}});if(n===epoch&&allowed()){backup.textContent=readinessSummary(r);if(r?.taxTestStarted===true)run.disabled=true;}}catch{if(n===epoch&&allowed())backup.textContent="Readiness unavailable.";}finally{ready.disabled=false;}};
 run.onclick=async()=>{if(!allowed()||attempted||run.disabled||!confirm("Run one synthetic tax PDF test? No real W-9 or vendor record. Both ordinary libraries remain closed."))return;attempted=true;run.disabled=true;const n=epoch;const valid=()=>n===epoch&&allowed();status.textContent="Running synthetic tax test…";const report=s=>{if(valid())status.textContent+="\n"+s;};try{await runTaxTest({control,rpc,upload,download,allowed:valid,report});report("TEST COMPLETED — verify provider denial logs before acceptance. Real custodian and genuine nonowner acceptance separate.");}catch{report("NOT ACCEPTED — stop and report; do not repeat.");}};
 return {clear(){epoch++;status.textContent=backup.textContent=probeStatus.textContent="";run.disabled=attempted;ready.disabled=false;probe.disabled=probed;}};
}
