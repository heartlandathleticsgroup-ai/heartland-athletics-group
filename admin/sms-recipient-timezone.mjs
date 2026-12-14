// Existing authenticated timezone operation; no dispatch or policy mutation.
import {normalizeNANPPhone,numberCountry} from "../subscribe/us-phone.mjs?v=2";
export function attachRecipientTimezone(panel,{allowed,save}){
 if(typeof allowed!=="function"||typeof save!=="function")throw Error("Timezone unavailable");
 const doc=panel.ownerDocument,el=(tag,text)=>{const node=doc.createElement(tag);if(text!==undefined)node.textContent=text;return node;};
 const box=el("section"),phone=el("input"),label=el("label","Your 10-digit U.S. or Canadian mobile number"),zone=el("select"),zoneLabel=el("label","Recipient timezone"),jur=el("input"),jurLabel=el("label","Recipient state or jurisdiction (two letters)"),confirmed=el("input"),confirmLabel=el("label","I personally confirm this recipient's timezone and jurisdiction."),submit=el("button","Save verified recipient timezone"),status=el("p");
 box.className="sms-owner-consent";phone.type="tel";phone.autocomplete="off";phone.placeholder="2175550123";phone.inputMode="tel";phone.maxLength=18;label.append(phone);
 for(const value of ["America/Chicago","America/New_York","America/Denver","America/Los_Angeles","America/Phoenix","America/Anchorage","America/Adak","Pacific/Honolulu","America/Puerto_Rico","America/Indiana/Indianapolis","Pacific/Guam","Pacific/Pago_Pago"]){const option=el("option",value);option.value=value;zone.append(option);}
 zoneLabel.append(zone);jur.maxLength=2;jur.autocomplete="off";jur.placeholder="IL";jurLabel.append(jur);
 confirmed.type="checkbox";confirmLabel.prepend(confirmed);submit.type="button";status.setAttribute("role","status");
 box.append(el("h3","Verify recipient timezone"),el("p","Enter your own confirmed mobile number, including the area code. No country code needed. Canadian timezone setup is pending separate compliance release. Saving a timezone does not authorize SMS delivery."),label,zoneLabel,jurLabel,confirmLabel,submit,status);panel.append(box);
 label.className=zoneLabel.className=jurLabel.className="sms-timezone-field";
 let epoch=0,busy=false;
 const clear=()=>{epoch++;phone.value="";zone.value="America/Chicago";jur.value="";confirmed.checked=false;status.textContent="";submit.disabled=busy;};
 const invalidate=()=>{epoch++;confirmed.checked=false;status.textContent="";};
 for(const node of [phone,zone,jur])node.addEventListener("input",invalidate);
 submit.addEventListener("click",async()=>{
  if(busy||!allowed())return;
  const dest=normalizeNANPPhone(phone.value),state=jur.value.trim().toUpperCase();
  if(numberCountry(dest)==="CA"){status.textContent="Canadian timezone setup is not yet available. Canadian enrollment and delivery remain closed.";return;}
  if(!dest||! /^[A-Z]{2}$/.test(state)||!confirmed.checked){status.textContent="Enter a valid 10-digit U.S. or Canadian mobile number and jurisdiction, then affirm the attestation.";return;}
  const n=epoch;busy=true;submit.disabled=true;status.textContent="Saving…";
  try{const result=await save({p_destination:dest,p_zone:zone.value,p_jurisdiction:state,p_confirmed:true});
   if(n!==epoch||!allowed())return;
   if(result?.ok!==true||result?.sendAuthorized!==false||typeof result.policyReviewed!=="boolean")throw Error("Verification unavailable");
   phone.value="";confirmed.checked=false;
   status.textContent=result.policyReviewed?"Recipient timezone verified. Sending is not authorized.":"Recipient timezone verified. Jurisdiction policy review remains outstanding. Sending is not authorized.";
  }catch{if(n===epoch&&allowed())status.textContent="Save not confirmed. Complete fresh administrator verification before trying again.";}
  finally{busy=false;submit.disabled=false;}
 });
 clear();return {clear};
}
