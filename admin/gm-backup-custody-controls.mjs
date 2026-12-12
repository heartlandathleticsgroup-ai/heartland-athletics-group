// Unmounted candidate. Actual release is independently gated in SQL and source.
import {createEncryptedStage,chooseStageDirectory,ENCRYPTED_STAGING_RELEASED} from "./gm-encrypted-stage.mjs";
import {stageAuthorizedCapture,BACKUP_CAPTURE_RELEASED} from "./gm-backup-capture.mjs";
export const CUSTODY_CONTROL_RELEASED=false;
export function custodyDecision(snapshot,action,reason){
 if(snapshot?.ok!==true||!Number.isSafeInteger(snapshot.revision)||snapshot.revision<1||typeof snapshot.assigned!=="boolean"||typeof snapshot.assignmentEnabled!=="boolean"||typeof snapshot.taxLibraryEnabled!=="boolean"||typeof reason!=="string"||!reason.trim()||reason.trim().length>500)throw Error("Fresh status and reason required");
 if(action==="assign"&&snapshot.assignmentEnabled&&!snapshot.assigned&&!snapshot.taxLibraryEnabled||action==="revoke"&&snapshot.assigned)return {p_action:action,p_data:{confirm:true,revision:snapshot.revision,reason:reason.trim()}};
 throw Error("Custody decision unavailable");
}
export function mountBackupStaging(host,{allowed,manifest,rpc,download,picker=globalThis.showDirectoryPicker}){
 if(!ENCRYPTED_STAGING_RELEASED||!BACKUP_CAPTURE_RELEASED)throw Error("Backup capture not released");
 const doc=host.ownerDocument,library=doc.createElement("select"),pass=doc.createElement("input"),confirmation=doc.createElement("input"),button=doc.createElement("button"),status=doc.createElement("pre");
 for(const name of ["business","tax"]){const o=doc.createElement("option");o.value=o.textContent=name;library.append(o);}
 for(const x of [pass,confirmation]){x.type="password";x.autocomplete="new-password";x.maxLength=1024;}
 pass.setAttribute("aria-label","Separate backup passphrase");confirmation.setAttribute("aria-label","Confirm backup passphrase");
 library.setAttribute("aria-label","Backup library");button.type="button";button.textContent="Select private local folder and stage encrypted backup";status.setAttribute("role","status");
 host.append(library,pass,confirmation,button,status);let epoch=0,busy=false;
 button.onclick=async()=>{if(!allowed()||busy||pass.value.length<16||pass.value!==confirmation.value||!confirm("Use an approved, private local destination, outside shared or synced storage? Only encrypted staging will be written; recovery and database backup remain separate."))return;
 const n=epoch,l=library.value;let password=pass.value;pass.value=confirmation.value="";busy=true;button.disabled=true;const valid=()=>n===epoch&&allowed()&&host.isConnected;
 try{const destination=await chooseStageDirectory({picker,approved:true});if(!valid())throw Error("Session unavailable");
 const sink=await createEncryptedStage({library:l,passphrase:password,confirmation:password,destination,approved:true});password="";if(!valid())throw Error("Session unavailable");
 const r=await stageAuthorizedCapture({library:l,confirm:true,allowed:valid,manifest,rpc,download,sink});if(valid())status.textContent="Encrypted staging complete: "+r.documents+" documents. Offline reconciliation, independent backup and recovery still required.";
 }catch{if(valid())status.textContent="Staging not confirmed. Preserve incomplete encrypted output; do not overwrite.";}finally{password="";busy=false;button.disabled=false;}};
 return {clear(){epoch++;pass.value=confirmation.value=status.textContent="";}};
}
export function mountCustodyControls(host,{allowed,rpc}){
 if(!CUSTODY_CONTROL_RELEASED)throw Error("Custody controls not released");
 const doc=host.ownerDocument,refresh=doc.createElement("button"),assign=doc.createElement("button"),revoke=doc.createElement("button"),reason=doc.createElement("input"),status=doc.createElement("pre");
 refresh.textContent="Review W-9 custody";assign.textContent="Assign Master-only tax custody";revoke.textContent="Revoke Master tax custody";reason.maxLength=500;reason.setAttribute("aria-label","Required custody decision reason");status.setAttribute("role","status");
 for(const b of [refresh,assign,revoke])b.type="button";host.append(refresh,reason,assign,revoke,status);
 let snapshot=null,epoch=0,busy=false;const render=()=>{assign.disabled=busy||!snapshot?.assignmentEnabled||snapshot.assigned||snapshot.taxLibraryEnabled;revoke.disabled=busy||!snapshot?.assigned;refresh.disabled=busy;};render();
 const run=async request=>{if(!allowed()||busy)return;const n=epoch;busy=true;render();try{const r=await rpc(request);if(n!==epoch||!allowed())return;if(r?.ok!==true||!Number.isSafeInteger(r.revision))throw Error("Unverified result");snapshot=r;status.textContent="Custody: "+(r.assigned?"assigned":"not assigned")+". Assignment lock: "+(r.assignmentEnabled?"open":"closed")+". Tax library: "+(r.taxLibraryEnabled?"open":"closed")+". Revision "+r.revision;}catch{if(n===epoch&&allowed()){snapshot=null;status.textContent="Custody state unverified; reload before further action.";}}finally{busy=false;render();}};
 refresh.onclick=()=>run({p_action:"status",p_data:{}});
 for(const [button,action] of [[assign,"assign"],[revoke,"revoke"]])button.onclick=()=>{if(!allowed()||busy)return;let req;try{req=custodyDecision(snapshot,action,reason.value);}catch{return;}if(!confirm(action==="assign"?"Assign persistent custody only to the pinned Master? This does not open the tax library.":"Revoke persistent tax custody and outstanding ordinary tax read permits? Previously delivered copies cannot be recalled."))return;reason.value="";return run(req);};
 return {clear(){epoch++;snapshot=null;reason.value=status.textContent="";render();}};
}
