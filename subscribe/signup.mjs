import {recipientClock} from "./sms-us-windows.mjs";
export function signupHours({state,zone},at=Date.now()){
 return [at,at+1200000].every(t=>recipientClock(state,zone,t)?.insideRequestedHours===true);
}
import {checkLocation,mountLocation} from "./recipient-location.mjs";
import {TOPICS,CONSENT,CONSENT_VERSION,validateRequest} from "./consent.mjs";
import {SPORTS as BASE_SPORTS,UPDATES,VERSION,SPORT_CONSENT_SUFFIX,selectionPayload,parsePublicSportCatalog} from "./sport-contract.mjs?v=northamerica1";
export const SIGNUP_RELEASE_ENABLED=true;
export const SMS_RELEASE_ENABLED=true;

// This draft UI cannot submit until the sport-aware contract, storage and delivery gates are implemented.
export const SPORT_PREFERENCES_READY=true;
export const ENDPOINT="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-subscriptions";
export function envelope(form,requestId,{smsEnabled=false}={}){
 if(form.sms.enabled&&!smsEnabled)throw Error("SMS is not available yet.");
 validateRequest(form);
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(requestId))throw Error("Invalid request.");
 return {action:"subscribe",requestId,version:CONSENT_VERSION,form};
}
export function createSignupClient({mode,request}){
 if(typeof request!=="function"||!(mode==="isolated"&&request!==globalThis.fetch||mode==="release"&&SIGNUP_RELEASE_ENABLED&&SPORT_PREFERENCES_READY))throw Error("Signup not released");
 return async payload=>{
  const response=await request(ENDPOINT,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(payload),cache:"no-store",credentials:"omit",redirect:"error",referrerPolicy:"no-referrer"});
  if(response.status!==202)throw Error("Request unavailable.");
  return true;
 };
}
export const SPORTS=Object.freeze([...BASE_SPORTS,Object.freeze(["all-sports","All current and future sports"])]);
export const UPDATE_TYPES=Object.freeze(UPDATES.map(([code,label])=>Object.freeze([code,label])));
export function createSportClient({mode,request}){
 if(typeof request!=="function"||!(mode==="isolated"&&request!==globalThis.fetch||mode==="release"&&SIGNUP_RELEASE_ENABLED&&SPORT_PREFERENCES_READY))throw Error("Sport signup not released");
 return async payload=>{
 const r=await request(ENDPOINT,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(payload),cache:"no-store",credentials:"omit",redirect:"error",referrerPolicy:"no-referrer"});
 if(payload.action==="sport-catalog"){if(r.status!==200)throw Error("Catalog unavailable");const v=await r.json();return {catalog:v.catalog,smsAvailable:v.smsAvailable===true};}
 if(r.status!==202)throw Error("Request unavailable");if(payload.form?.sms?.enabled){const v=await r.json(),c=v?.smsConfirmation;if(c?.number!=="+18339470815"||!/^JOIN [a-f0-9]{24}$/.test(c?.command)||c.expiresMinutes!==15)return {smsConfirmation:null};return {smsConfirmation:c};}return true;
 };
}
export function sportEnvelope(form,requestId,catalog,{smsEnabled=false}={}){
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(requestId)||form.sms.enabled&&!smsEnabled)throw Error("Channel unavailable.");
 const data=selectionPayload(form,catalog);
 if(data.sms.enabled)data.sms.location=checkLocation(data.sms.destination,form.sms.location);
 return {action:"sport-subscribe",requestId,version:VERSION,form:data};
}
// The receipt acknowledges a request, never exposes whether an address is new.
export function showEmailSignupReceipt(doc){
 const receipt=doc.getElementById("email-signup-receipt");
 if(!receipt)return false;
 doc.getElementById("release-status").hidden=true;
 doc.getElementById("subscriber-form").hidden=true;
 receipt.hidden=false;
 doc.getElementById("email-signup-receipt-heading").focus();
 return true;
}
// An allowlisted referral selects interests only; it never selects a channel or consent.
export function referralInterests(search,catalog){
 const params=new URLSearchParams(search);
 if(params.getAll("interest").length!==1)return null;
 const code=params.get("interest"),topic=code==="gus-macker"?"gus-macker":code==="enforcers"?"enforcers":null;
 return topic&&catalog.some(([sport])=>sport==="basketball")?{sports:["basketball"],updates:[topic]}:null;
}
export const SIGNUP_USAGE_UNTIL="2027-12-01T17:00:00Z";
export function attachSignup(doc,{call=null,catalog=BASE_SPORTS,smsEnabled=false,randomId=()=>crypto.randomUUID(),referral=null}={}){
 const $=id=>doc.getElementById(id),live=typeof call==="function";
 const location=live&&smsEnabled?mountLocation(doc):null;
 if(location){
  $("sms-channel-help").textContent="Reply STOP to opt out or HELP for help. START alone does not renew marketing consent.";
  $("signup-channel-title").textContent="Subscriptions";
  $("sms-channel").hidden=false;$("sms-channel").disabled=false;
  $("channel-description").textContent="Choose email, text alerts or both. U.S. mobile numbers only.";
  $("sms-availability").textContent=" SMS text notifications";
  $("sms-note-copy").textContent="U.S. text signup opens at 9 AM (noon on Texas Sundays) and closes at 6:40 PM local time. After you submit, open the prepared text or scan the QR code and tap Send within 15 minutes. Alerts start only after verification. Reply STOP to opt out or HELP for help. Message and data rates may apply.";
 }
 const guidance=location?"Choose your sports, updates and how you want to receive them.":"Choose your sports and update types. Email notifications only. Text alerts are unavailable.";
 const sportList=[...catalog,["all-sports","All current and future sports"]];
 const addOptions=(root,items)=>items.map(([code,title])=>{
  const label=doc.createElement("label"),input=doc.createElement("input");input.type="checkbox";input.value=code;label.append(input," "+title);root.append(label);return input;
 });
 const exclusivity=inputs=>{const all=inputs.at(-1);for(const s of inputs)s.addEventListener("change",()=>{if(!s.checked)return;if(s===all){for(const other of inputs)if(other!==all)other.checked=false;}else all.checked=false;});};
 const selected=controls=>controls.filter(x=>x.checked).map(x=>x.value);
 const sports=addOptions($("sports-options"),sportList),updates=addOptions($("update-options"),UPDATE_TYPES);exclusivity(sports);
 if(referral){for(const control of sports)control.checked=referral.sports.includes(control.value);for(const control of updates)control.checked=referral.updates.includes(control.value);}
 const overrides={};let requestId=null,busy=false;
 for(const x of [...sports,...updates])x.addEventListener("change",()=>{for(const c of ["email","sms"])if(!overrides[c]?.toggle.checked)$(c+"-consent").checked=false;});
 for(const c of ["email","sms"]){
  const enabled=$(c+"-enabled"),details=$(c+"-details"),consent=$(c+"-consent"),custom=$(c+"-customize"),root=$(c+"-custom-options");
  $(c+"-wording").textContent=CONSENT[c]+SPORT_CONSENT_SUFFIX;
  const sportRoot=doc.createElement("div"),updateRoot=doc.createElement("div"),toggle=doc.createElement("input"),label=doc.createElement("label");toggle.type="checkbox";label.append(toggle," Use different preferences for this channel");root.append(label,sportRoot,updateRoot);
  const sp=addOptions(sportRoot,sportList),up=addOptions(updateRoot,UPDATE_TYPES);exclusivity(sp);for(const x of [...sp,...up])x.addEventListener("change",()=>{consent.checked=false;});sportRoot.hidden=true;updateRoot.hidden=true;
  toggle.addEventListener("change",()=>{sportRoot.hidden=updateRoot.hidden=!toggle.checked;if(toggle.checked){for(const s of sp)s.checked=selected(sports).includes(s.value);for(const u of up)u.checked=selected(updates).includes(u.value);}consent.checked=false;});
  overrides[c]={toggle,sp,up,sportRoot,updateRoot};
  // Consent applies to the actual destination as well as the selected interests.
  $(c+"-destination").addEventListener("input",()=>{consent.checked=false;});
  const sync=()=>{details.hidden=!enabled.checked;$(c+"-destination").disabled=!live||!enabled.checked;if(!enabled.checked){$(c+"-destination").value="";consent.checked=false;toggle.checked=false;sportRoot.hidden=updateRoot.hidden=true;}};
  enabled.addEventListener("change",sync);sync();custom.hidden=false;
 }
 if(live&&!smsEnabled){$("sms-channel").disabled=true;$("sms-enabled").checked=false;$("sms-consent").checked=false;}
 $("adult").addEventListener("change",()=>{if(!$("adult").checked)for(const c of ["email","sms"])$(c+"-consent").checked=false;});
 const form=$("subscriber-form");
 form.addEventListener("input",()=>{if(!busy){requestId=null;$("signup-error").textContent="";$("release-status").textContent=live?guidance:"Email and SMS subscription preview — enrollment is not open. Do not enter personal information.";}});
 form.addEventListener("submit",async event=>{
  event.preventDefault();if(!live||busy)return;
  const choice=c=>{const o=overrides[c];return {enabled:$(c+"-enabled").checked,destination:$(c+"-destination").value,sports:selected(o.toggle.checked?o.sp:sports),updates:selected(o.toggle.checked?o.up:updates),consent:$(c+"-consent").checked};};
  let payload;try{payload=sportEnvelope({name:$("subscriber-name").value,adult:$("adult").checked,email:choice("email"),sms:{...choice("sms"),location:location?.()}},requestId??=randomId(),catalog.map(x=>x[0]),{smsEnabled});
  if(payload.form.sms.enabled&&!signupHours(payload.form.sms.location))throw Error("Sign up for texts from 9 AM (noon Sundays in Texas) until 6:40 PM local time. For email only, deselect texts.");
  }catch(e){$("signup-error").textContent=e.message;return;}
  const deadline=Date.now()+900000;busy=true;$("signup-fields").disabled=true;$("signup-error").textContent="";
  try{const result=await call(payload);form.reset();for(const x of [...sports,...updates])x.checked=false;for(const c of ["email","sms"]){const o=overrides[c];$(c+"-enabled").checked=false;$(c+"-consent").checked=false;$(c+"-destination").value="";$(c+"-details").hidden=true;$(c+"-destination").disabled=true;$(c+"-customize").open=false;o.toggle.checked=false;o.sportRoot.hidden=o.updateRoot.hidden=true;for(const x of [...o.sp,...o.up])x.checked=false;} $("subscriber-name").value="";$("adult").checked=false;requestId=null;const instruction=result?.smsConfirmation; $("release-status").textContent=payload.form.sms.enabled?(instruction?"To confirm your text subscription, send "+instruction.command+" to "+instruction.number+" from the number you entered within 15 minutes. Message and data rates may apply. SMS is not active until confirmed. Email selections are separate.":"Your request was received, but text confirmation instructions are unavailable. Contact H.A.G. for help. Email selections are separate."):"Thank you for connecting with H.A.G.! Your subscription request has been received. No further action is needed.";if(!payload.form.sms.enabled)showEmailSignupReceipt(doc);else{
   if(instruction&&$("join-panel")){
    try{const {present}=await import("./join.mjs");present(doc,instruction,deadline);return;}
    catch{/* Retain manual instructions when this enhancement cannot load. */}
   }
   $("release-status").tabIndex=-1;$("release-status").focus();}}
  catch{$("signup-error").textContent="Unable to complete the request. Please try again or contact H.A.G.";}
  finally{busy=false;$("signup-fields").disabled=false;}
 });
 $("subscriber-name").disabled=!live;$("subscribe-submit").disabled=!live;$("signup-fields").disabled=false;
 if(live){$("subscriber-name").autocomplete="name";$("email-destination").autocomplete="email";$("sms-destination").autocomplete="tel-national";$("release-status").textContent=guidance;}
}
if(typeof document!=="undefined"){
 if(SIGNUP_RELEASE_ENABLED&&SPORT_PREFERENCES_READY&&Date.now()<Date.parse(SIGNUP_USAGE_UNTIL)){
  const call=createSportClient({mode:"release",request:globalThis.fetch.bind(globalThis)});
  call({action:"sport-catalog"}).then(rows=>{const catalog=parsePublicSportCatalog(rows.catalog);attachSignup(document,{call,catalog,smsEnabled:SMS_RELEASE_ENABLED&&rows.smsAvailable,referral:referralInterests(window.location.search,catalog)});}).catch(()=>{document.getElementById("release-status").textContent="Subscriptions are currently unavailable.";});
 }else{attachSignup(document);document.getElementById("release-status").textContent="Email subscriptions are temporarily unavailable. Existing preference and unsubscribe links remain available.";}
}
