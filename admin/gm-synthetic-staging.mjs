// Isolated local acceptance: no document manifest, Storage, upload or mutation transport.
import {createEncryptedStage,chooseStageDirectory} from "./gm-encrypted-stage.mjs?v=1";
export const SYNTHETIC_STAGING_RELEASED=false;
export const FIXTURE_ID="20270000-0000-4000-8000-0000000000c1";
export const FIXTURE_PDF="%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n5 0 obj\n<< /Length 78 >>\nstream\nBT /F1 16 Tf 48 740 Td (HAG SYNTHETIC BACKUP STAGING - NO REAL RECORDS) Tj ET\nendstream\nendobj\nxref\n0 6\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \n0000000241 00000 n \n0000000311 00000 n \ntrailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n438\n%%EOF\n";
const EVENT="20270000-0000-4000-8000-0000000000c2";
export function fixture(){
 const capturedAt="2026-12-12T00:00:00Z";
 return {version:1,library:"business",capturedAt,documents:[{id:FIXTURE_ID,event_id:EVENT,category:"other",bucket_id:"hag-gm-documents-private",object_path:EVENT+"/"+FIXTURE_ID+".pdf",state:"ready",revision:2,byte_size:FIXTURE_PDF.length,title:"SYNTHETIC LOCAL STAGING — NO REAL RECORDS"}],audit:[{id:1,document_id:FIXTURE_ID,action:"reserve",recorded_at:capturedAt},{id:2,document_id:FIXTURE_ID,action:"finalize",recorded_at:capturedAt}]};
}
export async function runSyntheticStaging({allowed,status,selectDestination,passphrase,confirmation,approved,crypto=globalThis.crypto}){
 if(approved!==true||typeof passphrase!=="string"||passphrase.length<16||passphrase.length>1024||passphrase!==confirmation||!allowed())throw Error("Explicit local test approval required");
 const valid=()=>{if(!allowed())throw Error("Session unavailable");};
 const check=async()=>{valid();const r=await status({p_action:"status",p_data:{}});valid();if(r?.ok!==true||r.assigned!==false||r.assignmentEnabled!==false||r.taxLibraryEnabled!==false||r.revision!==1)throw Error("Dormant custody state required");};
 await check();
 // Selection occurs only via an explicit user-approved local destination callback.
 const destination=await selectDestination();valid();await check();
 const sink=await createEncryptedStage({library:"business",passphrase,confirmation,destination,approved:true,crypto});
 valid();const m=fixture();await sink.stage(FIXTURE_ID+".pdf",new Blob([FIXTURE_PDF],{type:"application/pdf"}));valid();
 await check();await sink.complete({before:m,after:m,source:m});valid();
 return {ok:true,documents:1,bytes:FIXTURE_PDF.length,synthetic:true,backupAccepted:false};
}
export function mountSyntheticStaging(host,{allowed,status,picker=globalThis.showDirectoryPicker}){
 if(!SYNTHETIC_STAGING_RELEASED)throw Error("Synthetic staging not released");
 const doc=host.ownerDocument,pass=doc.createElement("input"),confirmPass=doc.createElement("input"),button=doc.createElement("button"),out=doc.createElement("pre");
 pass.type=confirmPass.type="password";pass.autocomplete=confirmPass.autocomplete="new-password";pass.maxLength=confirmPass.maxLength=1024;
 pass.setAttribute("aria-label","New synthetic-only staging passphrase");confirmPass.setAttribute("aria-label","Confirm synthetic-only staging passphrase");
 button.type="button";button.textContent="Stage one synthetic local backup (no hosted file access)";out.setAttribute("role","status");
 const intro=doc.createElement("p");intro.textContent="Synthetic local backup acceptance only. Use a new test-only passphrase, not your administrator password. No production documents will be accessed. Offline recovery is separate.";host.append(intro,pass,confirmPass,button,out);let epoch=0,busy=false;
 if(typeof picker!=="function"){button.disabled=true;out.textContent="Local folder selection is unsupported in this browser. Use a supported desktop browser (Chrome or Edge).";}
 button.onclick=async()=>{if(!allowed()||busy||typeof picker!=="function")return;if(pass.value.length<16||pass.value!==confirmPass.value){out.textContent="Use matching test-only passphrases of at least 16 characters.";return;}if(!confirm("Use a new test-only passphrase and private local folder? Only synthetic encrypted files will be written. No hosted files will be accessed."))return;
 const n=epoch,valid=()=>n===epoch&&allowed()&&host.isConnected;let password=pass.value;pass.value=confirmPass.value="";busy=true;button.disabled=true;
 try{
 // Invoke native picker from click before asynchronous RPC to retain user activation.
 const parent=await picker({mode:"readwrite"});if(!valid())throw Error("Session unavailable");
 const r=await runSyntheticStaging({allowed:valid,status,passphrase:password,confirmation:password,approved:true,selectDestination:()=>chooseStageDirectory({picker:async()=>parent,approved:true})});
 if(valid())out.textContent="Synthetic encrypted staging complete: "+r.documents+" file, "+r.bytes+" bytes. Offline recovery still required; no production backup accepted.";
 }catch{if(valid())out.textContent="Staging not confirmed. Preserve any incomplete ciphertext; do not overwrite.";}finally{password="";busy=false;button.disabled=false;}};
 return {clear(){epoch++;pass.value=confirmPass.value=out.textContent="";}};
}
