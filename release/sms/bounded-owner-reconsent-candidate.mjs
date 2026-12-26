// REVIEW ONLY: PR142-derived owner interface. No production import, mounting, dispatch or gate changes.
import {validSelection,SPORTS,UPDATES} from "../../subscribe/sport-contract.mjs";
import {CONSENT} from "../../subscribe/consent.mjs";
import {SPORT_CONSENT_SUFFIX} from "../../subscribe/sport-contract.mjs";
export const OWNER_RECONSENT_RELEASED=false;
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(x);
const hex=b=>Array.from(b,x=>x.toString(16).padStart(2,"0")).join("");
const activeEvidence=v=>v?.evidenceKind==="active_expired_ack"&&v.priorRetained===true&&v.stopRetained===false&&v.withdrawn===false;
const sameChoices=(a,b)=>Array.isArray(a)&&Array.isArray(b)&&a.length===b.length&&new Set(a).size===a.length&&a.every(x=>b.includes(x));
export function parseConsentReview(v){
 if(v?.ok!==true||!((v.action==="inspect"&&v.stopRetained===true&&v.withdrawn===true)||(v.action==="inspect-active"&&activeEvidence(v)))||!uuid(v.method)||!Number.isSafeInteger(v.revision)||v.revision<1||!/^\d{4}$/.test(v.last4||"")||typeof v.stageAvailable!=="boolean"||!Array.isArray(v.sports)||!Array.isArray(v.updates))throw Error("Review unavailable");
 return v;
}
export function createOwnerReconsent({mode,allowed,rpc,cryptoSource=globalThis.crypto,clock=Date.now}={}){
 if(!(mode==="isolated"||mode==="owner"&&OWNER_RECONSENT_RELEASED)||typeof allowed!=="function"||typeof rpc!=="function"||rpc===globalThis.fetch)throw Error("Owner re-consent not released");
 let review=null,epoch=0,busy=false;
 const clear=()=>{epoch++;review=null;};
 const inspect=async()=>{clear();const n=epoch;if(!allowed())throw Error("Fresh verification required");let raw=await rpc("hag_sms_owner_reconsent",{p_action:"inspect"});if(n!==epoch||!allowed())throw Error("Review unavailable");
 if(raw?.ok===false&&raw.reason==="hold"){raw=await rpc("hag_sms_owner_reconsent",{p_action:"inspect-active"});}
 const v=parseConsentReview(raw);if(n!==epoch||!allowed())throw Error("Review unavailable");review=v;return v;};
 const stage=async({adult,consent,pilotApproval,sports,updates})=>{
  if(busy||!allowed()||!review?.stageAvailable||adult!==true||consent!==true||!validSelection(sports,updates))throw Error("Explicit new consent and valid interests required");
  const r=review,active=r.action==="inspect-active";
 if(active&&pilotApproval!==true)throw Error("Separate bounded delivery approval required");
 if(active&&(!sameChoices(sports,r.sports)||!sameChoices(updates,r.updates)))throw Error("Renewal requires your existing interests");
 busy=true;const n=epoch;review=null;
  try{
   const code=hex(cryptoSource.getRandomValues(new Uint8Array(12)));
   const hash=hex(new Uint8Array(await cryptoSource.subtle.digest("SHA-256",new TextEncoder().encode(code))));
   if(n!==epoch||!allowed())throw Error("Review unavailable");
   const v=await rpc("hag_sms_owner_reconsent",{p_action:active?"stage-active-pilot":"stage",p_method:r.method,p_revision:r.revision,p_request:cryptoSource.randomUUID(),p_hash:hash,p_sports:[...(active?r.sports:sports)],p_updates:[...(active?r.updates:updates)],p_adult:true,p_consent:true});
   const expiry=Date.parse(v?.expiresAt),remaining=expiry-clock();
   if(n!==epoch||!allowed()||v?.ok!==true||!(active?v.action==="stage-active-pilot"&&activeEvidence(v):v.action==="stage"&&v.stopRetained===true&&v.withdrawn===true)||!Number.isFinite(remaining)||remaining<=0||remaining>905000)throw Error("Consent staging not confirmed");
   return {command:"JOIN "+code,number:"+18339470815",expiresAt:v.expiresAt};
  }finally{busy=false;}
 };
 return {inspect,stage,clear};
}
export function attachOwnerReconsent(panel,{mode,allowed,rpc,cryptoSource,clock}={}){
 const api=createOwnerReconsent({mode,allowed,rpc,cryptoSource,clock}),doc=panel.ownerDocument;
 const el=(tag,text)=>{const x=doc.createElement(tag);if(text!==undefined)x.textContent=text;return x;};
 const box=el("section"),load=el("button","Load fresh-consent review"),status=el("p"),fields=el("fieldset"),details=el("p"),sports=el("div"),updates=el("div"),adult=el("input"),consent=el("input"),approval=el("input"),submit=el("button","Request new JOIN code"),receipt=el("p");
 box.className="sms-owner-consent";sports.className=updates.className="sms-owner-consent-options";
 load.type=submit.type="button";adult.type=consent.type=approval.type="checkbox";status.setAttribute("role","status");receipt.setAttribute("role","status");
 const controls=(root,items)=>items.map(([value,label])=>{const x=el("input"),l=el("label",label);x.type="checkbox";x.value=value;l.prepend(x);root.append(l);return x;});
 const sp=controls(sports,[...SPORTS,["all-sports","All current and future sports"]]),up=controls(updates,UPDATES);
 const adultLabel=el("label","I am at least 18 and authorized to use this number."),consentLabel=el("label",CONSENT.sms+SPORT_CONSENT_SUFFIX);
 const approvalLabel=el("label","Separately authorize one confirmation attempt, at most two SMS segments, for this exact renewed number only. No retries. Approval does not itself send a message.");approvalLabel.prepend(approval);
 adultLabel.prepend(adult);consentLabel.prepend(consent);fields.append(details,el("h4","Choose sports"),sports,el("h4","Choose updates"),updates,adultLabel,consentLabel,approvalLabel,submit);
 box.append(el("h3","Fresh SMS consent — owner only"),load,status,fields,receipt);panel.append(box);
 let uiEpoch=0;
 const reset=()=>{uiEpoch++;api.clear();details.textContent="";status.textContent="";fields.hidden=true;fields.disabled=true;adult.checked=consent.checked=approval.checked=false;approvalLabel.hidden=true;approval.disabled=true;for(const x of [...sp,...up])x.checked=false;receipt.textContent="";};
 reset();
 load.addEventListener("click",async()=>{reset();if(!allowed())return;const n=uiEpoch;try{const v=await api.inspect();if(n!==uiEpoch||!allowed())return;const active=v.action==="inspect-active";approvalLabel.hidden=!active;approval.disabled=!active;details.textContent="Number ending "+v.last4+(active?". Earlier consent is retained; the expired confirmation stays cancelled. A fresh opt-in is required.":". STOP remains active until a genuine new JOIN.");if(active){for(const x of sp)x.checked=v.sports.includes(x.value);for(const x of up)x.checked=v.updates.includes(x.value);}fields.hidden=false;fields.disabled=!v.stageAvailable;status.textContent=v.stageAvailable?(active?"Confirm your existing interests and explicitly consent again.":"Select your interests and explicitly consent."):(active?"Renewal held until policy and supported confirmation delivery are ready.":"Fresh-consent admission is closed.");}catch{if(n===uiEpoch&&allowed())status.textContent="Review unavailable.";}});
 for(const x of [...sp,...up])x.addEventListener("change",()=>{consent.checked=approval.checked=false;if(sp.includes(x)&&x.checked){if(x.value==="all-sports"){for(const y of sp)if(y!==x)y.checked=false;}else sp.at(-1).checked=false;}});
 submit.addEventListener("click",async()=>{if(fields.disabled||!allowed())return;fields.disabled=true;const n=uiEpoch;try{const v=await api.stage({adult:adult.checked,consent:consent.checked,pilotApproval:approval.checked,sports:sp.filter(x=>x.checked).map(x=>x.value),updates:up.filter(x=>x.checked).map(x=>x.value)});if(n!==uiEpoch||!allowed())return;fields.hidden=true;receipt.textContent="Text "+v.command+" to "+v.number+" from your own number before "+v.expiresAt+". This request is not confirmed until the signed JOIN is received.";}catch{if(n===uiEpoch&&allowed()){reset();status.textContent="New consent request not confirmed. Reload before retry.";}}});return {clear:reset};
}
