// Narrow authenticated manual-review candidate; no enrollment or transport action.
export const SMS_MANUAL_REVIEW_ENABLED=false;
const NAME="hag_sms_invalid_join_review";
const sid=x=>typeof x==="string"&&/^SM[0-9a-f]{32}$/i.test(x);
export function parseReview(v){
 if(v?.ok!==true||v.action!=="inspect"||!sid(v.reference)||typeof v.created!=="string"||v.created.length>50||!Number.isFinite(Date.parse(v.created))||!Number.isSafeInteger(v.revision)||v.revision<1||typeof v.last4!=="string"||!/^\d{4}$/.test(v.last4)||v.classification!=="Invalid JOIN format (code withheld)"||v.stopRetained!==true||v.withdrawn!==true)throw Error("Review unavailable");
 return v;
}
export function resolutionArgs(v,confirmed){if(confirmed!==true)throw Error("Explicit review required");const r=parseReview(v);return {p_action:"resolve",p_ref:r.reference,p_created:r.created,p_revision:r.revision,p_confirm:true};}
export function attachSmsManualReview(panel,{allowed,rpc,enabled=SMS_MANUAL_REVIEW_ENABLED}={}){
 if(!enabled||!panel)return {clear(){}};
 const doc=panel.ownerDocument,node=(tag,text)=>{const el=doc.createElement(tag);if(text!==undefined)el.textContent=text;return el;};
 const section=node("section"),load=node("button","Review invalid JOIN"),status=node("p"),detail=node("div"),confirm=node("input"),label=node("label","I confirm this was an invalid JOIN test, not a request to stop texts."),apply=node("button","Resolve this manual review only");
 section.className="workspace-queue";load.type=apply.type="button";load.className=apply.className="secondary";status.setAttribute("role","status");confirm.type="checkbox";label.prepend(confirm);section.append(node("h4","SMS manual review"),node("p","This action does not restore consent, clear STOP or send any message."),load,status,detail,label,apply);panel.append(section);
 let epoch=0,review=null;
 const live=()=>allowed()&&!panel.hidden;
 function clear(){epoch++;review=null;confirm.checked=false;label.hidden=apply.hidden=true;apply.disabled=true;detail.replaceChildren();status.textContent="Load after fresh administrator verification.";load.disabled=false;}
 confirm.addEventListener("change",()=>{apply.disabled=!review||!confirm.checked||!live();});
 load.addEventListener("click",async()=>{if(!live())return;clear();const n=epoch;load.disabled=true;try{const v=parseReview(await rpc(NAME,{p_action:"inspect"}));if(n!==epoch||!live())return;review=v;detail.append(node("p","SMS number ending "+v.last4),node("p",v.classification),node("p","Received: "+v.created),node("p","STOP active; consent withdrawn."));label.hidden=apply.hidden=false;status.textContent="Confirm only if you recognize this exact reply.";}catch{if(n===epoch&&live())status.textContent="Review unavailable. No changes made. Fresh verification or further review may be required.";}finally{if(n===epoch)load.disabled=false;}});
 apply.addEventListener("click",async()=>{if(!live()||!review||!confirm.checked)return;const args=resolutionArgs(review,true),n=++epoch;review=null;apply.disabled=load.disabled=true;try{const v=await rpc(NAME,args);if(n!==epoch||!live())return;if(v?.ok!==true||v.action!=="resolve"||v.stopRetained!==true||v.withdrawn!==true)throw Error("Resolution not confirmed");clear();status.textContent="Manual review resolved. STOP and withdrawn consent retained. No SMS sent.";}catch{if(n===epoch&&live()){clear();status.textContent="Resolution not confirmed. Reload the review before any retry.";}}});
 clear();return {clear};
}
