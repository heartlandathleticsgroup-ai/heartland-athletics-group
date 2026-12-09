// H.A.G. OWNER-ONLY TEMPORARY BROWSER ACCEPTANCE
// Exact reviewed base: fbb3476c69cf20848bc4ae462b2a721e1516b162
// This helper is NOT the production frontend. It never submits inquiry data,
// changes production records, sends email, refreshes authentication, or enables a gate.
// Run only on the genuine H.A.G. Administration Center after fresh owner sign-in.
// Close or reload the tab to remove this preview. Do not run on another website.
(async()=>{
"use strict";
const allowedOrigins=["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"];
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co",KEY="sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon",STORAGE="hag-admin-auth-v1";
if(!allowedOrigins.includes(location.origin)||location.pathname!=="/admin/"){console.log("Open the genuine H.A.G. Administration Center first.");return;}
const REF=/^#inquiry=([a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12})$/.exec(location.hash)?.[1];
if(!REF){console.log("Open the accepted inquiry reference link first.");return;}
const live=document.getElementById("authorized-panel");
if(!live||live.hidden){console.log("Signed-out preview denied. Sign in with a fresh passkey first.");return;}
if(document.getElementById("hag-owner-preview")){console.log("Preview already open. Reload to start a new test.");return;}
let session;try{session=JSON.parse(sessionStorage.getItem(STORAGE)||"null");}catch{}
const bearer=session?.access_token;session=null;
if(typeof bearer!=="string"||!bearer){console.log("No existing administrator session. Sign in again.");return;}
let active=true,simulatedAttempts=0,liveLookups=0;
const stillAllowed=()=>{try{return active&&!live.hidden&&JSON.parse(sessionStorage.getItem(STORAGE)||"null")?.access_token===bearer;}catch{return false;}};
const json=async(path,init={})=>{
 if(!stillAllowed())throw Error("Session unavailable");
 const r=await fetch(BASE+path,{...init,headers:{apikey:KEY,Authorization:"Bearer "+bearer,"Content-Type":"application/json"},credentials:"omit",redirect:"error",cache:"no-store",signal:AbortSignal.timeout(12000)});
 if(!r.ok)throw Error("Fresh owner verification required");
 return r.json();
};
try{
 const user=await json("/auth/v1/user");
 if(user?.email?.toLowerCase()!=="jhawkins@heartlandathleticsgroup.com"){console.log("Owner-only preview denied.");return;}
 const proof=await json("/rest/v1/rpc/hag_native_inquiry_lookup",{method:"POST",body:JSON.stringify({p_id:REF})});
 if(proof?.id!==REF||proof.notification!=="accepted"||proof.contact_name!=="H.A.G. Owner Acceptance Test"||proof.contact_email!=="jhawkins@heartlandathleticsgroup.com"||proof.message!=="Phase 6E private inquiry acceptance test."){console.log("Expected accepted record not verified.");return;}
}catch{console.log("Fresh owner verification required. Sign out and sign back in with a passkey.");return;}
const contract=(()=>{

// Locked candidate. No network, credentials, or live browser registration.
const INQUIRY_RELEASE_ENABLED=false;
const TOPICS=Object.freeze({
  "Heartland Enforcers Basketball Club": "enforcers-inquiry",
  "Athlete or family updates": "athlete-family-inquiry",
  "Multi-sport camps or clinics": "multi-sport-inquiry",
  "Sport-specific training": "sport-training-inquiry",
  "Speed, agility, or performance training": "performance-inquiry",
  "Competitions, tournaments, or events": "events-inquiry",
  "Sponsorship or community partnership": "sponsorship-inquiry",
  "Gus Macker - Quincy business sponsorship": "sponsorship-inquiry",
  "2027 Gus Macker Community Support": "gus-macker-support-inquiry",
  "Facility or venue partnership": "facility-inquiry",
  "Coaching or team connection": "coaching-inquiry",
  "Volunteer opportunities": "volunteer-inquiry",
  "Local athlete or team recognition": "recognition-inquiry",
  "General question": "general-inquiry"
});
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const control=/[\x00-\x1f\x7f]/;
const badMessage=/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/;
function normalizeInquiry(value){
 if(!value||typeof value!=="object"||Array.isArray(value)||Object.keys(value).sort().join(",")!=="email,interest,message,name,phone,requestId")throw Error("Invalid inquiry");
 if(!uuid(value.requestId)||!Object.hasOwn(TOPICS,value.interest)||["name","email","phone","message"].some(k=>typeof value[k]!=="string"))throw Error("Invalid inquiry");
 if(value.name.length>240||value.email.length>508||value.phone.length>64||value.message.length>8000)throw Error("Invalid inquiry");
 const name=value.name.trim(),email=value.email.trim().toLowerCase(),message=value.message.replace(/\r\n?/g,"\n").trim();
 let phone=value.phone.trim();
 if(phone){if(!/^[+0-9(). -]+$/.test(phone))throw Error("Invalid phone");phone=phone.replace(/[(). -]/g,"");if(/^[2-9][0-9]{9}$/.test(phone))phone="+1"+phone;else if(/^1[2-9][0-9]{9}$/.test(phone))phone="+"+phone;if(!/^\+[1-9][0-9]{7,14}$/.test(phone))throw Error("Invalid phone");}
 if(!name||name.length>120||control.test(name)||email.length>254||control.test(email)||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||!message||message.length>4000||badMessage.test(message))throw Error("Invalid inquiry");
 return Object.freeze({requestId:value.requestId,name,email,phone:phone||null,interest:value.interest,message,topic:TOPICS[value.interest]});
}
function fixedNotification(id){
 if(!uuid(id))throw Error("Invalid notification identity");
 // Intentionally no user-entered text, address, phone, or message in mail.
 return Object.freeze({from:"no-reply@heartlandathleticsgroup.com",to:"jhawkins@heartlandathleticsgroup.com",subject:"New H.A.G. website inquiry",text:"A new website inquiry is available in the H.A.G. Administration Center.\n\nReference: "+id+"\nhttps://heartlandathleticsgroup.com/admin/#inquiry="+id+"\n"});
}

return {INQUIRY_RELEASE_ENABLED,normalizeInquiry};
})();

const browser=(()=>{
const {INQUIRY_RELEASE_ENABLED,normalizeInquiry}=contract;

// No production wiring until the same-origin route, challenge and rollback pass.
// No auto-fallback after an uncertain native submission: duplicate risk.
function attachInquiryCandidate(form,{enabled=INQUIRY_RELEASE_ENABLED,challenge,submit,randomId,status}={}){
 if(!enabled||!form||typeof challenge!=="function"||typeof submit!=="function"||typeof randomId!=="function"||typeof status!=="function")return false;
 let busy=false,requestId=null,signature=null,complete=false;
 form.addEventListener("submit",async event=>{
  event.preventDefault();if(busy||complete)return;
  if(!form.checkValidity())return;
  let inquiry;try{
   const data=new FormData(form);const fields=Object.fromEntries(["name","email","phone","interest","message"].map(k=>[k,String(data.get(k)??"")]));
   const key=JSON.stringify(fields);if(signature!==null&&key!==signature){status("An earlier submission may have been received. Contact H.A.G. before changing and resending it.");return;}
   requestId??=randomId();signature=key;
   inquiry=normalizeInquiry({requestId,...fields});
  }catch{status("Please check your contact details and message.");if(!busy){requestId=null;signature=null;}return;}
  busy=true;const button=form.querySelector('button[type="submit"]');if(button)button.disabled=true;
  status("Verifying and sending your inquiry…");
  try{
   const result=await submit({challenge:await challenge(),inquiry:{requestId:inquiry.requestId,name:inquiry.name,email:inquiry.email,phone:inquiry.phone??"",interest:inquiry.interest,message:inquiry.message}});
   if(result?.ok===true&&result.reference===requestId){complete=true;form.reset();status("Your inquiry has been received. Thank you for connecting with H.A.G. Submission reference: "+requestId);}
   else status("Receipt not confirmed. Retry the same details or contact H.A.G. directly.");
  }catch{status("Receipt not confirmed. Retry the same details or contact H.A.G. directly.");}
  finally{busy=false;if(button)button.disabled=complete;}
 });return true;
}

return {attachInquiryCandidate};
})();

const transport=(()=>{
const {INQUIRY_RELEASE_ENABLED}=contract;const {attachInquiryCandidate}=browser;


const ENDPOINT="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiries";
// Separate action/widget; existing AI challenge is untouched.
function inquiryWidgetSize(width){return Number.isFinite(width)&&width>=300?"flexible":"compact";}
const ATTEMPT_KEY="hag.inquiry.pending.v1",uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/.test(v);
function inquiryAttemptGuard(storage){
 return {
  begin(id){try{if(!uuid(id)||!storage)return false;const prior=storage.getItem(ATTEMPT_KEY);if(prior!==null&&prior!==id)return false;storage.setItem(ATTEMPT_KEY,id);return storage.getItem(ATTEMPT_KEY)===id;}catch{return false;}},
  complete(id){try{if(uuid(id)&&storage?.getItem(ATTEMPT_KEY)===id)storage.removeItem(ATTEMPT_KEY);}catch{}},
  blocked(){try{return !storage||storage.getItem(ATTEMPT_KEY)!==null;}catch{return true;}}
 };
}
function browserStorage(){try{return globalThis.sessionStorage;}catch{return null;}}
function mountInquiryForm(form,{enabled=INQUIRY_RELEASE_ENABLED,turnstile,siteKey,container,status,request=(url,init)=>globalThis.fetch(url,init),randomId=()=>crypto.randomUUID(),attemptGuard=inquiryAttemptGuard(browserStorage())}={}){
 if(!enabled||!form||!turnstile||typeof siteKey!=="string"||!siteKey||!container||typeof status!=="function")return false;
 if(attemptGuard.blocked()){status("An earlier inquiry may have been sent, or secure browser storage is unavailable. Contact H.A.G. directly before submitting again.");return false;}
 let widget,pending=null;
 const settle=(err,token)=>{if(!pending)return;const p=pending;pending=null;clearTimeout(p.timer);if(err)p.reject(Error("Challenge unavailable"));else p.resolve(token);};
 try{
 widget=turnstile.render(container,{sitekey:siteKey,action:"hag_inquiry",size:inquiryWidgetSize(container.getBoundingClientRect?.().width),"response-field":false,execution:"execute",appearance:"interaction-only",retry:"never","refresh-expired":"never","refresh-timeout":"never",callback:token=>typeof token==="string"&&token.length>0&&token.length<=2048?settle(false,token):settle(true),"error-callback":()=>settle(true),"expired-callback":()=>settle(true),"timeout-callback":()=>settle(true)});
 }catch{return false;}
 const challenge=()=>new Promise((resolve,reject)=>{
  if(pending){reject(Error("Challenge busy"));return;}
  pending={resolve,reject,timer:setTimeout(()=>settle(true),30000)};
  try{turnstile.reset(widget);turnstile.execute(widget);}catch{settle(true);}
 });
 return attachInquiryCandidate(form,{enabled:true,challenge,randomId,status,submit:async body=>{
  if(!attemptGuard.begin(body.inquiry.requestId))throw Error("Submission not safe to retry");
  const r=await request(ENDPOINT,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body),credentials:"omit",redirect:"error",cache:"no-store",signal:AbortSignal.timeout(12000)});
  if(r.redirected)return null;
  if(r.status===400||r.status===403){attemptGuard.complete(body.inquiry.requestId);return null;}
  if(r.status!==202)return null;
  const result=await r.json();if(result?.ok===true&&result.reference===body.inquiry.requestId)attemptGuard.complete(body.inquiry.requestId);return result;
 }});
}

return {mountInquiryForm,inquiryAttemptGuard};
})();

const lookup=(()=>{

// Optional module for existing inquiry panel, unmounted until release.
const id=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const NATIVE_INQUIRY_ADMIN_ENABLED=false;
// Fragment only: never transmit the record reference in URL queries or referrers.
function inquiryReference(hash){
 const m=typeof hash==='string'&&/^#inquiry=([0-9a-f-]{36})$/.exec(hash);
 return m&&id(m[1])?m[1]:null;
}
function parseInquiryDetail(v,reference){
 if(v===null)return null;
 if(!v||v.id!==reference||!id(v.id)||!["queued","held","accepted","expired"].includes(v.notification)||!["new","reviewing","contacted","resolved","archived"].includes(v.status)||["contact_name","contact_email","message","interest","created_at"].some(k=>typeof v[k]!=="string")||v.contact_phone!==null&&typeof v.contact_phone!=="string")throw Error("Invalid detail");
 return v;
}
function attachNativeInquiryLookup(panel,{enabled=NATIVE_INQUIRY_ADMIN_ENABLED,allowed,rpc}={}){
 if(!enabled||!panel||typeof allowed!=="function"||typeof rpc!=="function")return {clear(){},async open(){return false;}};
 const doc=panel.ownerDocument,el=(tag,t)=>{const e=doc.createElement(tag);if(t!==undefined)e.textContent=t;return e;};
 const section=el("section"),input=el("input"),label=el("label","Inquiry reference"),button=el("button","Look up inquiry"),status=el("p"),out=el("div");let epoch=0;
 section.className="workspace-queue";input.autocomplete="off";input.maxLength=36;label.append(input);button.type="button";button.className="secondary";status.setAttribute("role","status");
 section.append(el("h4","Website inquiry reference"),label,button,status,out);panel.append(section);
 const clear=()=>{epoch++;input.value="";out.replaceChildren();status.textContent="";button.disabled=false;};
 input.addEventListener("input",()=>{epoch++;out.replaceChildren();status.textContent="";button.disabled=false;});
 const lookup=async()=>{
  const reference=input.value.trim().toLowerCase(),n=++epoch;
  out.replaceChildren();if(!allowed()||!id(reference)){status.textContent="Enter a valid reference after fresh administrator verification.";return false;}
  button.disabled=true;
  try{const v=parseInquiryDetail(await rpc("hag_native_inquiry_lookup",{p_id:reference}),reference);if(n!==epoch||!allowed()||panel.hidden)return false;if(!v){status.textContent="No matching native inquiry.";return true;}
   const dl=el("dl");dl.className="record-card";
   for(const [key,label] of [["contact_name","Name"],["contact_email","Email"],["contact_phone","Phone"],["interest","Interest"],["message","Message"],["status","Workflow"],["notification","Email notification"],["created_at","Received"]])dl.append(el("dt",label),el("dd",v[key]??"—"));
   out.append(dl);status.textContent=v.notification==="accepted"?"Gmail accepted the notification; inbox delivery is not independently verified.":"Inquiry saved; notification status shown separately.";return true;
  }catch{if(n===epoch&&allowed())status.textContent="Lookup unavailable. Fresh administrator verification required.";return false;}finally{if(n===epoch)button.disabled=false;}
 };
 button.addEventListener("click",()=>void lookup());
 const open=async reference=>{if(!allowed()||!id(reference))return false;input.value=reference;return lookup();};
 return {clear,open};
}

return {attachNativeInquiryLookup,NATIVE_INQUIRY_ADMIN_ENABLED,inquiryReference};
})();

const dashboard=(()=>{

// Presentation only: no credentials, data queries, storage or authorization decisions.
const MODULES=Object.freeze(["overview","contacts","inquiries","subscribers","preferences","consent","suppressions","email","sms","website","events","sponsors","media","enforcers","mobile","security"]);
function selectModule(root,id){
 if(!MODULES.includes(id)||!root||root.hidden)return false;
 const buttons=Array.from(root.querySelectorAll("[data-module]"));
 const panels=Array.from(root.querySelectorAll("[data-module-panel]"));
 if(!buttons.some(b=>b.dataset.module===id)||!panels.some(p=>p.dataset.modulePanel===id))return false;
 for(const b of buttons)b.setAttribute("aria-pressed",String(b.dataset.module===id));
 for(const p of panels)p.hidden=p.dataset.modulePanel!==id;
 return true;
}
function attachDashboard(root){
 if(!root)return;
 root.querySelectorAll("[data-module]").forEach(button=>button.addEventListener("click",()=>selectModule(root,button.dataset.module)));
 // Reset navigation after sign-out/lock, but never reveal the authorization container.
 if(typeof MutationObserver==="function"){
  let wasHidden=root.hidden;
  new MutationObserver(()=>{const hidden=root.hidden;if(wasHidden&&!hidden)selectModule(root,"overview");wasHidden=hidden;}).observe(root,{attributes:true,attributeFilter:["hidden"]});
 }
}


return {selectModule,attachDashboard};
})();

const records=(()=>{
const {attachNativeInquiryLookup,NATIVE_INQUIRY_ADMIN_ENABLED,inquiryReference}=lookup;const {selectModule}=dashboard;


// Separate, fresh-proof records tools. Original communications reader remains unchanged.
const VIEWS=Object.freeze({
 contacts:[["display_name","Name"],["channel","Channel"],["destination","Contact method"],["adult_confirmed","Adult confirmed"],["verified","Verified"],["created_at","Created"]],
 subscribers:[["display_name","Name"],["destination","Contact method"],["channel","Channel"],["status","Preference status"],["sports","Sports"],["update_types","Update types"],["verified","Verified"],["suppressed","Suppression active"],["revision","Revision"],["updated_at","Updated"]],
 inquiries:[["contact_name","Name"],["contact_email","Email"],["contact_phone","Phone"],["topic_code","Topic"],["message","Message"],["status","Internal status"],["source","Source"],["created_at","Received"]]
});
const STATES=["new","reviewing","contacted","resolved","archived"];
const uuid=x=>typeof x==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const count=x=>Number.isSafeInteger(x)&&x>=0;
const textValue=x=>x==null?"—":typeof x==="boolean"?x?"Yes":"No":typeof x==="string"||typeof x==="number"?String(x):Array.isArray(x)&&x.every(y=>typeof y==="string")?x.join(", "):"—";
function searchArgs(view,query,channel,offset){
 if(!Object.hasOwn(VIEWS,view)||typeof query!=="string"||query.trim().length<2||query.length>150||![null,"email","sms"].includes(channel)||view==="inquiries"&&channel!==null||!count(offset)||offset>100000||offset%50)throw Error("Invalid search");
 return {p_action:view,p_query:query.trim(),p_channel:channel,p_offset:offset};
}
function parseSearch(v,view){
 if(!Object.hasOwn(VIEWS,view)||v?.ok!==true||v.version!==1||v.action!==view||!Array.isArray(v.rows)||v.rows.length>51||v.rows.some(r=>!r||typeof r!=="object"||Array.isArray(r)||view==="inquiries"&&(!uuid(r.id)||!STATES.includes(r.status))))throw Error("Invalid search response");
 return {rows:v.rows.slice(0,50),more:v.rows.length===51};
}
function statusArgs(id,expected,status,confirm){
 if(!uuid(id)||!STATES.includes(expected)||!STATES.includes(status)||status===expected||confirm!==true)throw Error("Invalid status change");
 return {p_action:"inquiry-status",p_id:id,p_expected:expected,p_status:status,p_confirm:true};
}
function parseReport(v){
 if(v?.ok!==true||v.version!==1||v.action!=="report"||!count(v.contacts)||!count(v.suppressedMethods)||!v.inquiries||typeof v.inquiries!=="object"||Array.isArray(v.inquiries)||Object.entries(v.inquiries).some(([k,n])=>!STATES.includes(k)||!count(n))||!Array.isArray(v.preferences)||v.preferences.length>6||v.preferences.some(r=>!["email","sms"].includes(r.channel)||!["active","pending","withdrawn"].includes(r.status)||!count(r.count))||!Array.isArray(v.sports)||v.sports.length>40||v.sports.some(r=>typeof r.code!=="string"||typeof r.label!=="string"||typeof r.active!=="boolean"||!count(r.explicit_email)||!count(r.explicit_sms))||!Array.isArray(v.updates)||v.updates.length>50||v.updates.some(r=>typeof r.code!=="string"||typeof r.label!=="string"||typeof r.scope!=="string"))throw Error("Invalid report");
 return v;
}
function attachRecordOperations(root,{allowed,rpc,nativeLookupEnabled=NATIVE_INQUIRY_ADMIN_ENABLED}){
 let generation=0;
 const panels=Array.from(root.querySelectorAll("[data-record-operations]"));
 const report=root.querySelector("[data-record-report]");
 const live=s=>allowed()&&!root.hidden&&!s.closest("[data-module-panel]").hidden;
 const inquiryPanel=panels.find(s=>s.dataset.recordOperations==="inquiries");
 const nativeLookup=attachNativeInquiryLookup(inquiryPanel,{enabled:nativeLookupEnabled,allowed:()=>!!inquiryPanel&&live(inquiryPanel),rpc});
 const call=args=>{if(!allowed())throw Error("Access unavailable");return rpc("hag_admin_record_operations",args);};
 const node=(tag,t)=>{const x=document.createElement(tag);x.textContent=t;return x;};
 function clear(){
  generation++;nativeLookup.clear();
  for(const s of panels){s.querySelector("[data-record-query]").value="";s.querySelector("[data-record-results]").replaceChildren();s.querySelector("[data-record-status]").textContent="Search stored records after fresh sign-in.";s.querySelector("[data-record-prev]").hidden=true;s.querySelector("[data-record-next]").hidden=true;s.dataset.offset="0";const ch=s.querySelector("[data-record-channel]");if(ch)ch.value="";}
  report.querySelector("[data-record-report-results]").replaceChildren();report.querySelector("[data-record-report-status]").textContent="Refresh aggregate report after fresh sign-in.";
 }
 async function search(s,offset){
  if(!live(s))return;
  const serial=++generation,view=s.dataset.recordOperations,out=s.querySelector("[data-record-results]"),status=s.querySelector("[data-record-status]"),query=s.querySelector("[data-record-query]").value,channel=s.querySelector("[data-record-channel]")?.value||null;
  out.replaceChildren();s.querySelector("[data-record-prev]").hidden=true;s.querySelector("[data-record-next]").hidden=true;
  try{
   const args=searchArgs(view,query,channel,offset);status.textContent="Searching secure records…";
   const page=parseSearch(await call(args),view);if(serial!==generation||!live(s))return;
   s.dataset.offset=String(offset);
   for(const row of page.rows){
    const dl=document.createElement("dl");dl.className="record-card";
    for(const [field,label] of VIEWS[view])dl.append(node("dt",label),node("dd",textValue(row[field])));
    if(view==="inquiries"){
     const dd=document.createElement("dd"),select=document.createElement("select"),label=node("label","Change internal status (no message sent)");label.append(select);
     for(const state of STATES){const opt=node("option",state);opt.value=state;select.append(opt);}select.value=row.status;
     const button=node("button","Update internal status");button.type="button";button.className="secondary";button.addEventListener("click",async()=>{
      if(!live(s)||serial!==generation||select.value===row.status||!globalThis.confirm("Change this inquiry's internal status? No email or SMS will be sent."))return;
      const nextStatus=select.value,stamp=++generation;button.disabled=true;select.disabled=true;s.querySelector("[data-record-prev]").hidden=true;s.querySelector("[data-record-next]").hidden=true;
      try{const result=await call(statusArgs(row.id,row.status,nextStatus,true));if(stamp!==generation||!live(s))return;if(result?.ok!==true||result.version!==1||result.action!=="inquiry-status"||result.status!==nextStatus)throw Error("Status uncertain");out.replaceChildren();status.textContent="Internal status updated. Run the search again to refresh.";}
      catch{if(stamp===generation&&live(s)){out.replaceChildren();status.textContent="Status not confirmed. Search again before retrying.";}}
     });dd.append(label,button);dl.append(node("dt","Workflow"),dd);
    }
    out.append(dl);
   }
   status.textContent=page.rows.length?"Records "+(offset+1)+"–"+(offset+page.rows.length)+(page.more?" · more available":""):"No matching records.";
   s.querySelector("[data-record-prev]").hidden=offset===0;s.querySelector("[data-record-next]").hidden=!page.more||offset>=100000;
  }catch{if(serial===generation&&live(s))status.textContent="Search requires at least two characters and fresh administrator verification. Sign in again if needed.";}
 }
 for(const s of panels){
  const reset=()=>{generation++;s.dataset.offset="0";s.querySelector("[data-record-results]").replaceChildren();s.querySelector("[data-record-status]").textContent="Run search.";s.querySelector("[data-record-prev]").hidden=true;s.querySelector("[data-record-next]").hidden=true;};
  s.querySelector("[data-record-query]").addEventListener("input",reset);
  s.querySelector("[data-record-channel]")?.addEventListener("change",reset);
  s.querySelector("[data-record-search]").addEventListener("click",()=>void search(s,0));
  s.querySelector("[data-record-prev]").addEventListener("click",()=>void search(s,Math.max(0,Number(s.dataset.offset)-50)));
  s.querySelector("[data-record-next]").addEventListener("click",()=>void search(s,Number(s.dataset.offset)+50));
 }
 report.querySelector("[data-record-report-load]").addEventListener("click",async()=>{
  if(!live(report))return;const serial=++generation,out=report.querySelector("[data-record-report-results]"),status=report.querySelector("[data-record-report-status]");out.replaceChildren();status.textContent="Loading aggregate report…";
  try{
   const r=parseReport(await call({p_action:"report"}));if(serial!==generation||!live(report))return;
   const dl=document.createElement("dl");dl.className="record-card";
   dl.append(node("dt","Contact records"),node("dd",String(r.contacts)),node("dt","Suppressed contact methods"),node("dd",String(r.suppressedMethods)));
   for(const state of STATES)dl.append(node("dt","Inquiries: "+state),node("dd",String(r.inquiries[state]||0)));
   for(const p of r.preferences)dl.append(node("dt",p.channel.toUpperCase()+" preference records: "+p.status),node("dd",String(p.count)));
   out.append(dl,node("h4","Sports preference catalog"));
   for(const sport of r.sports){const card=document.createElement("dl");card.className="record-card";card.append(node("dt",sport.label+" ("+sport.code+")"),node("dd",sport.active?"Active catalog entry":"Inactive catalog entry"),node("dt","Explicit active email preferences"),node("dd",String(sport.explicit_email)),node("dt","Explicit active SMS preferences"),node("dd",String(sport.explicit_sms)));out.append(card);}
   out.append(node("h4","Update types"));for(const u of r.updates)out.append(node("p",u.label+" ("+u.code+") — "+u.scope));
   status.textContent="Aggregate snapshot. Preference counts are records, not unique people or send-eligible audiences; explicit sports exclude all-sports selections.";
  }catch{if(serial===generation&&live(report))status.textContent="Report unavailable. Fresh administrator sign-in required.";}
 });
 for(const b of root.querySelectorAll("[data-module]"))b.addEventListener("click",clear);
 async function openLinkedInquiry(win=globalThis.window){
  if(!nativeLookupEnabled||!allowed()||!win||!inquiryPanel)return false;
  const reference=inquiryReference(win.location.hash);if(!reference)return false;
  clear();if(!selectModule(root,"inquiries")||!live(inquiryPanel))return false;
  if(!await nativeLookup.open(reference)||!live(inquiryPanel)||inquiryReference(win.location.hash)!==reference)return false;
  // Clear only after authorized navigation; no reference stored in local/session storage.
  try{win.history.replaceState(null,"",win.location.pathname+win.location.search);}catch{}
  return true;
 }
 // Existing authorization controller owns the root's hidden state. Observe it without
 // changing the separately pinned authentication or dashboard HTML release.
 if(nativeLookupEnabled&&typeof MutationObserver==="function"){
  let wasHidden=root.hidden;
  new MutationObserver(()=>{
   const hidden=root.hidden,entering=wasHidden&&!hidden;wasHidden=hidden;
   if(entering)queueMicrotask(()=>{if(!root.hidden&&allowed())void openLinkedInquiry();});
  }).observe(root,{attributes:true,attributeFilter:["hidden"]});
  globalThis.window?.addEventListener("hashchange",()=>{if(!root.hidden&&allowed())void openLinkedInquiry();});
  if(!root.hidden)queueMicrotask(()=>{if(allowed())void openLinkedInquiry();});
 }
 clear();return {clear,openLinkedInquiry};
}

return {attachRecordOperations};
})();

const site=(()=>{
const INQUIRY_SITE_ENABLED=false,INQUIRY_SITE_KEY="0x4AAAAAAGoMQPTbzMhGeQZl";
const mountInquiryForm=(form,options)=>{
 const memory=new Map(),storage={getItem:k=>memory.get(k)??null,setItem:(k,v)=>memory.set(k,v),removeItem:k=>memory.delete(k)};
 return transport.mountInquiryForm(form,{...options,attemptGuard:transport.inquiryAttemptGuard(storage),request:async()=>{simulatedAttempts++;return new Response(null,{status:503});}});
};


const SCRIPT="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
function loadInquiryWidget(doc,win){
 if(win.turnstile?.render)return Promise.resolve(win.turnstile);
 return new Promise((resolve,reject)=>{
  const timer=win.setTimeout(()=>reject(Error("Verification unavailable")),10000);
  const settle=()=>{win.clearTimeout(timer);if(win.turnstile?.render)resolve(win.turnstile);else reject(Error("Verification unavailable"));};
  let script=[...doc.querySelectorAll("script[src]")].find(s=>s.src===SCRIPT);
  if(!script){script=doc.createElement("script");script.src=SCRIPT;script.async=true;script.defer=true;script.addEventListener("load",settle,{once:true});script.addEventListener("error",()=>{win.clearTimeout(timer);reject(Error("Verification unavailable"));},{once:true});doc.head.append(script);}
  else{script.addEventListener("load",settle,{once:true});script.addEventListener("error",()=>{win.clearTimeout(timer);reject(Error("Verification unavailable"));},{once:true});if(win.turnstile?.render)settle();}
 });
}
async function attachInquirySite(doc,win,{enabled=INQUIRY_SITE_ENABLED,siteKey=INQUIRY_SITE_KEY}={}){
 if(!enabled||!siteKey)return false;
 const form=doc.getElementById("interest-form"),container=doc.getElementById("native-inquiry-challenge"),status=doc.getElementById("native-inquiry-status");
 if(!form||!container||!status)return false;
 // Only on cutover: prevent submission while native verification initializes.
 // The cutover artifact separately disables native HTML submission and removes the Formspree action.
 // Reject a mismatched cached page rather than enable two submission routes.
 if(form.getAttribute("action")!=="/contact/"||form.getAttribute("data-native-cutover")!=="true")return false;
 const button=form.querySelector('button[type="submit"]'),fields=form.querySelector('fieldset.native-inquiry-fields');
 if(!button||!fields)return false;
 const block=event=>{event.preventDefault();status.textContent="Preparing secure verification. Please wait."};
 form.addEventListener("submit",block);button.disabled=true;status.hidden=false;
 try{
  const ts=await loadInquiryWidget(doc,win);container.hidden=false;
  const ok=mountInquiryForm(form,{enabled:true,turnstile:ts,siteKey,container,status:t=>{status.textContent=t;}});
  if(!ok)throw Error("Verification unavailable");
  form.removeEventListener("submit",block);fields.disabled=false;button.disabled=false;status.textContent="";return true;
 }catch{
  // No attempt was made; fail closed for JS users and offer direct contact.
  container.hidden=true;status.textContent="Secure verification is unavailable. Please contact H.A.G. at info@heartlandathleticsgroup.com or reload this page.";
  return false;
 }
}


return {attachInquirySite};
})();

const host=document.createElement("section");host.id="hag-owner-preview";
const shadow=host.attachShadow({mode:"closed"});
const el=(tag,t)=>{const n=document.createElement(tag);if(t!==undefined)n.textContent=t;return n;};
const css=new CSSStyleSheet();css.replaceSync(".native-inquiry-fields{border:0;margin:0;padding:0;min-inline-size:0;display:grid;gap:12px}\n.native-inquiry-fields input,.native-inquiry-fields select,.native-inquiry-fields textarea{box-sizing:border-box;min-width:0;max-width:100%}\n#native-inquiry-challenge{max-width:100%;min-width:0}\n#native-inquiry-status{overflow-wrap:anywhere}\n.native-inquiry-fields button{min-height:44px;white-space:normal}\n"+"\n:host{display:block;padding:12px;margin:12px auto;max-width:760px;background:white;color:#172438;border:2px solid #d9aa45;border-radius:12px}*{box-sizing:border-box}[hidden]{display:none!important}button{cursor:pointer}#preview-width{max-width:100%;margin:auto}.owner-note{padding:10px;background:#f4f6fa;border-radius:8px}.module-panel{min-width:0}.connect-form{opacity:1!important;transform:none!important}");
shadow.adoptedStyleSheets=[css];
for(const href of ["/assets/css/styles.css?v=20261127-mobile-branding-connected2","/admin/admin.css","/admin/dashboard.css?v=3c2b-plan1-admin-workspace-release1"]){const link=el("link");link.rel="stylesheet";link.href=href;shadow.append(link);}
const title=el("h2","H.A.G. owner acceptance — preview only"),note=el("p","No real form submission or email will be sent. The stored inquiry below is the already accepted test record.");note.className="owner-note";
const close=el("button","Close preview"),probe=el("button","Test both locked endpoints"),result=el("p","Fresh owner lookup authorization verified.");result.setAttribute("role","status");
shadow.append(title,note,close,probe,result);
let observer;const cleanup=()=>{active=false;observer?.disconnect();controls?.clear();host.remove();};
let controls;
close.type=probe.type="button";close.addEventListener("click",cleanup);
const panel=el("div");panel.id="preview-width";shadow.append(panel);
const t=el("template");t.innerHTML="<form id=\"interest-form\"\n          class=\"connect-form reveal\"\n          action=\"/contact/\" data-native-cutover=\"true\"\n          method=\"POST\"\n        >\n          <fieldset class=\"native-inquiry-fields\" disabled>\n\n          <label>\n            Name\n            <input\n              type=\"text\"\n              name=\"name\"\n              placeholder=\"Your name\"\n              autocomplete=\"name\"\n              required\n            />\n          </label>\n\n          <label>\n            Email\n            <input\n              type=\"email\"\n              name=\"email\"\n              placeholder=\"you@example.com\"\n              autocomplete=\"email\"\n              required\n            />\n          </label>\n\n          <label>\n            Phone\n            <input\n              type=\"tel\"\n              name=\"phone\"\n              placeholder=\"Your phone number\"\n              autocomplete=\"tel\"\n            />\n          </label>\n\n          <label>\n            I’m interested in\n            <select name=\"interest\" required>\n              <option value=\"\">Select one</option>\n\n              <option value=\"Heartland Enforcers Basketball Club\">\n                Heartland Enforcers Basketball Club\n              </option>\n\n              <option value=\"Athlete or family updates\">\n                Athlete or family updates\n              </option>\n\n              <option value=\"Multi-sport camps or clinics\">\n                Multi-sport camps or clinics\n              </option>\n\n              <option value=\"Sport-specific training\">\n                Sport-specific training\n              </option>\n\n              <option value=\"Speed, agility, or performance training\">\n                Speed, agility, or performance training\n              </option>\n\n              <option value=\"Competitions, tournaments, or events\">\n                Competitions, tournaments, or events\n              </option>\n\n              <option value=\"Sponsorship or community partnership\">\n                Sponsorship or community partnership\n              </option>\n\n              <option value=\"Gus Macker - Quincy business sponsorship\">Gus Macker - Quincy business sponsorship</option>\n              <option value=\"2027 Gus Macker Community Support\">\n                2027 Gus Macker Community Support\n              </option>\n\n              <option value=\"Facility or venue partnership\">\n                Facility or venue partnership\n              </option>\n\n              <option value=\"Coaching or team connection\">\n                Coaching or team connection\n              </option>\n\n              <option value=\"Volunteer opportunities\">\n                Volunteer opportunities\n              </option>\n\n              <option value=\"Local athlete or team recognition\">\n                Local athlete or team recognition\n              </option>\n\n              <option value=\"General question\">\n                General question\n              </option>\n            </select>\n          </label>\n\n          <label>\n            Message\n            <textarea aria-describedby=\"interest-guidance\"\n              name=\"message\"\n              rows=\"6\"\n              placeholder=\"Tell us how you would like to connect with H.A.G.\"\n              required\n            ></textarea>\n          </label>\n\n          <p id=\"interest-guidance\" class=\"form-note\" aria-live=\"polite\">Share the details relevant to your inquiry. Please do not include sensitive personal information.</p>\n          <div id=\"native-inquiry-challenge\" hidden></div>\n          <p id=\"native-inquiry-status\" class=\"form-note\" role=\"status\" aria-live=\"polite\">Preparing secure verification. If unavailable, contact info@heartlandathleticsgroup.com.</p>\n          <button class=\"btn btn-primary\" type=\"submit\" disabled>\n            Send Message\n          </button>\n\n          </fieldset>\n          <noscript><p class=\"form-note\">Secure online inquiries require JavaScript. Please contact info@heartlandathleticsgroup.com directly.</p></noscript>\n          <p class=\"form-note\">Your inquiry is stored securely for H.A.G. staff. Cloudflare Turnstile helps prevent automated abuse. An inquiry does not subscribe you to email or SMS updates.</p>\n        </form>";
const form=t.content.querySelector("form");form.classList.remove("reveal");
// Extra local-only brake: even a broken preview can never perform HTML submission.
form.addEventListener("submit",e=>e.preventDefault(),true);
form.querySelector('button[type="submit"]').textContent="Test preview submission (no send)";
panel.append(el("h3","Native contact form — local preview"),form);
const scopedDoc={getElementById:id=>shadow.getElementById(id),querySelectorAll:q=>document.querySelectorAll(q),createElement:t=>document.createElement(t),head:document.head};
const adminTemplate=el("template");adminTemplate.innerHTML="<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n<meta name=\"robots\" content=\"noindex,nofollow\">\n<meta name=\"referrer\" content=\"strict-origin\">\n<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self' https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.2/dist/umd/supabase.js https://challenges.cloudflare.com; frame-src https://challenges.cloudflare.com; style-src 'self'; img-src 'self' data:; connect-src https://unrqbfngcgvqnytxbtgj.supabase.co https://challenges.cloudflare.com https://hag-assistant-public.heartlandathleticsgroup.workers.dev; base-uri 'none'; form-action https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-control/oauth/gmail/launch https://accounts.google.com/o/oauth2/v2/auth; object-src 'none'\">\n<title>H.A.G. Administration | Secure Sign In</title>\n<link rel=\"stylesheet\" href=\"./admin.css\">\n<link rel=\"stylesheet\" href=\"./dashboard.css?v=3c2b-plan1-admin-workspace-release1\">\n<script type=\"module\" src=\"./dashboard.mjs?v=cms2\"></script>\n<script defer src=\"https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.2/dist/umd/supabase.js\" integrity=\"sha384-A97u3Qnt9GZHURO9YJZRe7VQgGUeFzcv6I1oIGnUTxQrCxnpQMwR0/G8F2zt9abZ\" crossorigin=\"anonymous\"></script>\n<script type=\"module\" src=\"./auth.js?v=gmail-connected2-email-optout1-plan4-records2-admin-workspace-release1-ai4-public6-analytics1-profiles1\"></script>\n<link rel=\"stylesheet\" href=\"./cms.css?v=2\">\n<link rel=\"stylesheet\" href=\"/assets/css/cms-public.css?v=3\">\n</head>\n<body>\n<header><img src=\"/assets/assets/hag-logo.png\" width=\"58\" height=\"58\" alt=\"Heartland Athletics Group logo\"><div class=\"wordmark\"><span>Heartland</span><span>Athletics</span><span>Group</span><small>Compete. Develop. Inspire.</small></div></header>\n<main>\n<section class=\"card\" aria-labelledby=\"page-title\">\n<p class=\"eyebrow\">Authorized staff only</p><h1 id=\"page-title\">Administration Center</h1>\n<p id=\"notice\" role=\"status\" aria-live=\"polite\">Checking secure sign-in availability…</p>\n<noscript><p>JavaScript is required for secure administrator sign-in. No administrative information is available here without authentication.</p></noscript>\n<div id=\"login-panel\" hidden>\n<button id=\"passkey-login\" type=\"button\" class=\"blue\" hidden>Sign in with Face ID, Touch ID or passkey</button>\n<p id=\"passkey-hint\" class=\"muted\" hidden>Use an approved passkey with device verification. Password sign-in still requires an authenticator code.</p>\n<form id=\"login-form\">\n<label for=\"email\">Staff email</label><input id=\"email\" type=\"email\" autocomplete=\"username\" required maxlength=\"254\">\n<label for=\"password\">Password</label><input id=\"password\" type=\"password\" autocomplete=\"current-password\" required>\n<button class=\"gold\" type=\"submit\">Secure sign in</button>\n</form>\n<p class=\"muted\">Accounts are provisioned privately by H.A.G. There is no public signup.</p>\n</div>\n<div id=\"enroll-panel\" hidden>\n<h2>Set up authenticator MFA</h2><p>Use Apple Passwords or another authenticator app. Do not share your setup key or codes.</p>\n<button id=\"start-enroll\" type=\"button\" class=\"gold\">Generate authenticator setup</button>\n<div id=\"enroll-details\" hidden>\n<img id=\"qr\" alt=\"Authenticator enrollment QR code\" width=\"192\" height=\"192\">\n<p>On the same device, use this setup key in your authenticator instead of scanning the QR code:</p>\n<code id=\"setup-key\"></code>\n<form id=\"enroll-form\"><label for=\"enroll-code\">Six-digit verification code</label><input id=\"enroll-code\" type=\"text\" inputmode=\"numeric\" autocomplete=\"one-time-code\" pattern=\"[0-9]{6}\" maxlength=\"6\" required><button class=\"gold\" type=\"submit\">Verify and enable MFA</button></form>\n</div></div>\n<div id=\"challenge-panel\" hidden><h2>Two-step verification</h2><p>Enter the current six-digit code from your authenticator.</p>\n<form id=\"challenge-form\"><label for=\"factor\">Authenticator</label><select id=\"factor\" required></select><label for=\"challenge-code\">Verification code</label><input id=\"challenge-code\" type=\"text\" inputmode=\"numeric\" autocomplete=\"one-time-code\" pattern=\"[0-9]{6}\" maxlength=\"6\" required><button class=\"gold\" type=\"submit\">Verify</button></form></div>\n<div id=\"authorized-panel\" hidden>\n<div class=\"dashboard-intro\"><p class=\"eyebrow\">Administration dashboard</p><h2>H.A.G. command center</h2><p class=\"muted\">Manage website content and review H.A.G. operational records.</p></div>\n<p class=\"muted\" data-cms-status role=\"status\" aria-live=\"polite\">Content not loaded.</p><div class=\"dashboard-layout\"><nav class=\"module-nav\" aria-label=\"Administration modules\"><p class=\"module-group\">Website management</p><button type=\"button\" class=\"module-link\" data-module=\"overview\" aria-controls=\"module-overview\" aria-pressed=\"true\">Overview</button>\n<button type=\"button\" class=\"module-link\" data-module=\"website\" aria-controls=\"module-website\" aria-pressed=\"false\">Website Content</button>\n<button type=\"button\" class=\"module-link\" data-module=\"events\" aria-controls=\"module-events\" aria-pressed=\"false\">Events</button>\n<button type=\"button\" class=\"module-link\" data-module=\"sponsors\" aria-controls=\"module-sponsors\" aria-pressed=\"false\">Sponsors</button>\n<button type=\"button\" class=\"module-link\" data-module=\"media\" aria-controls=\"module-media\" aria-pressed=\"false\">Media Library</button>\n<button type=\"button\" class=\"module-link\" data-module=\"enforcers\" aria-controls=\"module-enforcers\" aria-pressed=\"false\">Heartland Enforcers</button>\n<p class=\"module-group\">Communications</p><button type=\"button\" class=\"module-link\" data-module=\"contacts\" aria-controls=\"module-contacts\" aria-pressed=\"false\">Contacts</button>\n<button type=\"button\" class=\"module-link\" data-module=\"inquiries\" aria-controls=\"module-inquiries\" aria-pressed=\"false\">Inquiries</button>\n<button type=\"button\" class=\"module-link\" data-module=\"subscribers\" aria-controls=\"module-subscribers\" aria-pressed=\"false\">Email &amp; SMS Subscribers</button>\n<button type=\"button\" class=\"module-link\" data-module=\"preferences\" aria-controls=\"module-preferences\" aria-pressed=\"false\">Topic Preferences</button>\n<button type=\"button\" class=\"module-link\" data-module=\"consent\" aria-controls=\"module-consent\" aria-pressed=\"false\">Consent History</button>\n<button type=\"button\" class=\"module-link\" data-module=\"suppressions\" aria-controls=\"module-suppressions\" aria-pressed=\"false\">Suppressions</button>\n<button type=\"button\" class=\"module-link\" data-module=\"email\" aria-controls=\"module-email\" aria-pressed=\"false\">Email Campaigns <span class=\"module-state\">Review &amp; send</span></button>\n<button type=\"button\" class=\"module-link\" data-module=\"sms\" aria-controls=\"module-sms\" aria-pressed=\"false\">SMS Campaigns <span class=\"module-state\">Inactive</span></button>\n<button type=\"button\" class=\"module-link\" data-module=\"analytics\" aria-controls=\"module-analytics\" aria-pressed=\"false\">Analytics &amp; Performance</button><button type=\"button\" class=\"module-link\" data-module=\"assistant\" aria-controls=\"module-assistant\" aria-pressed=\"false\">AI Assistant <span class=\"module-state\">Private pilot</span></button><p class=\"module-group\">System</p><button type=\"button\" class=\"module-link\" data-module=\"mobile\" aria-controls=\"module-mobile\" aria-pressed=\"false\">Mobile app <span class=\"module-state\">Inactive</span></button>\n<button type=\"button\" class=\"module-link\" data-module=\"security\" aria-controls=\"module-security\" aria-pressed=\"false\">Security</button></nav><div class=\"module-content\"><section id=\"module-overview\" class=\"module-panel\" data-module-panel=\"overview\" aria-labelledby=\"heading-overview\"><p class=\"eyebrow\">Overview</p><h3 id=\"heading-overview\">Your H.A.G. command center</h3><p>Manage website content, review communications records and prepare subscriber email announcements. Campaign delivery depends on current readiness and explicit approval.</p><div class=\"cms-actions\"><button type=\"button\" class=\"gold\" data-cms-open=\"website\">Manage news</button><button type=\"button\" class=\"secondary\" data-cms-open=\"events\">Manage events</button><button type=\"button\" class=\"secondary\" data-cms-open=\"sponsors\">Manage sponsors</button><button type=\"button\" class=\"secondary\" data-cms-open=\"media\">Media library</button></div><button type=\"button\" class=\"secondary\" data-cms-refresh>Refresh website activity</button><div class=\"foundation-grid\"><div><strong data-cms-count=\"news\">—</strong><p>Published news</p></div><div><strong data-cms-count=\"event\">—</strong><p>Published events</p></div><div><strong data-cms-count=\"sponsor\">—</strong><p>Published sponsor entries</p></div><div><strong data-cms-drafts>—</strong><p>Drafts / unpublished edits</p></div></div><div class=\"plan-block\" data-record-report><h4>Administrative reporting and sports preferences</h4><p>Aggregate stored contacts, inquiry statuses, subscription preference records and sports catalog. No recipient addresses or messages in this report.</p><button type=\"button\" class=\"secondary\" data-record-report-load>Refresh administrative report</button><p role=\"status\" aria-live=\"polite\" data-record-report-status></p><div data-record-report-results></div></div><div class=\"plan-block\" data-sms-operations-summary><h4>SMS operational summary</h4><p>Read-only stored status, verification counts, pending reviews and segment reservations. Does not connect, activate or send through Twilio.</p><button type=\"button\" class=\"secondary\" data-sms-summary-load>Refresh SMS summary</button><p data-sms-summary-status role=\"status\" aria-live=\"polite\"></p><div data-sms-summary-results></div></div></section>\n<section id=\"module-website\" class=\"module-panel\" data-module-panel=\"website\" hidden aria-labelledby=\"heading-website\"><p class=\"eyebrow\">Website content</p><h3 id=\"heading-website\">News and announcements</h3><p>Save drafts privately. Publish only reviewed public content.</p><div data-cms-kind=\"news\"></div></section>\n<section id=\"module-events\" class=\"module-panel\" data-module-panel=\"events\" hidden aria-labelledby=\"heading-events\"><p class=\"eyebrow\">Events</p><h3 id=\"heading-events\">Tournaments, camps and clinics</h3><p>Save drafts privately. Publish only reviewed public content.</p><div data-cms-kind=\"event\"></div></section>\n<section id=\"module-sponsors\" class=\"module-panel\" data-module-panel=\"sponsors\" hidden aria-labelledby=\"heading-sponsors\"><p class=\"eyebrow\">Sponsors</p><h3 id=\"heading-sponsors\">Sponsorship management</h3><p>Save drafts privately. Publish only reviewed public content.</p><div data-cms-kind=\"sponsor\"></div></section>\n<section id=\"module-media\" class=\"module-panel\" data-module-panel=\"media\" hidden aria-labelledby=\"heading-media\"><p class=\"eyebrow\">Media</p><h3 id=\"heading-media\">Media library</h3><div data-cms-media-library></div></section>\n<section id=\"module-enforcers\" class=\"module-panel\" data-module-panel=\"enforcers\" hidden aria-labelledby=\"heading-enforcers\"><p class=\"eyebrow\">Heartland Enforcers</p><h3 id=\"heading-enforcers\">Teams and rosters</h3><p>Future club management tools. No player or family information is loaded.</p><p class=\"module-status\">Not connected · planned module</p></section>\n<section id=\"module-contacts\" class=\"module-panel\" data-module-panel=\"contacts\" data-reader=\"contacts\" hidden aria-labelledby=\"heading-contacts\"><p class=\"eyebrow\">Contacts</p><h3 id=\"heading-contacts\">Contact records and methods</h3><p>Review consolidated contact profiles. Inquiry submission alone does not grant marketing consent. Original record tools are preserved below.</p><button type=\"button\" class=\"secondary\" data-load>Load / refresh records</button><p class=\"muted\" data-read-status role=\"status\" aria-live=\"polite\">Select Load records to view this page.</p><div class=\"records\" data-records></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-next hidden>Next page</button></div><div class=\"plan-block\" data-record-operations=\"contacts\"><h4>Search all stored contacts</h4><p>Search the database, not just this page. Fresh administrator verification required. Contact records do not establish marketing consent.</p><label>Search <input type=\"search\" data-record-query maxlength=\"150\" autocomplete=\"off\" placeholder=\"Name or contact method\"></label><label>Channel <select data-record-channel><option value=\"\">All channels</option><option value=\"email\">Email</option><option value=\"sms\">SMS</option></select></label><button type=\"button\" class=\"secondary\" data-record-search>Search records</button><p role=\"status\" aria-live=\"polite\" data-record-status></p><div class=\"records\" data-record-results></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-record-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-record-next hidden>Next page</button></div></div></section>\n<section id=\"module-inquiries\" class=\"module-panel\" data-module-panel=\"inquiries\" data-reader=\"inquiries\" hidden aria-labelledby=\"heading-inquiries\"><p class=\"eyebrow\">Inquiries</p><h3 id=\"heading-inquiries\">Stored inquiries</h3><p>Only records stored in HAG Administration appear here. Existing Formspree submissions remain in Formspree until separately migrated.</p><button type=\"button\" class=\"secondary\" data-load>Load / refresh records</button><p class=\"muted\" data-read-status role=\"status\" aria-live=\"polite\">Select Load records to view this page.</p><div class=\"records\" data-records></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-next hidden>Next page</button></div><div class=\"plan-block\" data-record-operations=\"inquiries\"><h4>Search all stored inquiries</h4><p>Search the database, not just this page. Fresh administrator verification required. Update internal status only; Formspree records and messages are unaffected.</p><label>Search <input type=\"search\" data-record-query maxlength=\"150\" autocomplete=\"off\" placeholder=\"Name, contact, topic or status\"></label><button type=\"button\" class=\"secondary\" data-record-search>Search records</button><p role=\"status\" aria-live=\"polite\" data-record-status></p><div class=\"records\" data-record-results></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-record-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-record-next hidden>Next page</button></div></div></section>\n<section id=\"module-subscribers\" class=\"module-panel\" data-module-panel=\"subscribers\" data-reader=\"subscribers\" hidden aria-labelledby=\"heading-subscribers\"><p class=\"eyebrow\">Subscribers</p><h3 id=\"heading-subscribers\">Email and SMS opt-ins</h3><p>Review subscribers by contact, channel and preference status. Active suppressions override opt-ins.</p><label for=\"subscriber-channel\">Channel filter</label><select id=\"subscriber-channel\" data-channel><option value=\"\">All channels</option><option value=\"email\">Email</option><option value=\"sms\">SMS</option></select><button type=\"button\" class=\"secondary\" data-load>Load / refresh records</button><p class=\"muted\" data-read-status role=\"status\" aria-live=\"polite\">Select Load records to view this page.</p><div class=\"records\" data-records></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-next hidden>Next page</button></div><div class=\"plan-block\" data-record-operations=\"subscribers\"><h4>Search all stored subscribers</h4><p>Search the database, not just this page. Fresh administrator verification required. Results include sports and update preferences; a preference is not permission to send.</p><label>Search <input type=\"search\" data-record-query maxlength=\"150\" autocomplete=\"off\" placeholder=\"Name, contact, sport or update type\"></label><label>Channel <select data-record-channel><option value=\"\">All channels</option><option value=\"email\">Email</option><option value=\"sms\">SMS</option></select></label><button type=\"button\" class=\"secondary\" data-record-search>Search records</button><p role=\"status\" aria-live=\"polite\" data-record-status></p><div class=\"records\" data-record-results></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-record-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-record-next hidden>Next page</button></div></div></section>\n<section id=\"module-preferences\" class=\"module-panel\" data-module-panel=\"preferences\" data-reader=\"preferences\" hidden aria-labelledby=\"heading-preferences\"><p class=\"eyebrow\">Preferences</p><h3 id=\"heading-preferences\">Communication topics</h3><p>Review selected sports and topics by contact. Original topic counts and sports catalog remain available below.</p><button type=\"button\" class=\"secondary\" data-load>Load / refresh records</button><p class=\"muted\" data-read-status role=\"status\" aria-live=\"polite\">Select Load records to view this page.</p><div class=\"records\" data-records></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-next hidden>Next page</button></div><div class=\"plan-block\" data-sport-catalog-admin><h4>Manage sports catalog</h4><p>Catalog entries control choices offered to subscribers. Editing a label or adding an entry does not opt anyone in. Deactivation is refused when active or pending subscribers explicitly selected the sport. Existing stored consent remains unchanged.</p><button type=\"button\" class=\"secondary\" data-catalog-load>Load sports catalog</button><div data-catalog-list class=\"plan-drafts\"></div><button type=\"button\" class=\"secondary\" data-catalog-new disabled>New sport</button><label>Sport code <input data-catalog-code maxlength=\"40\" autocomplete=\"off\" disabled></label><label>Display label <input data-catalog-label maxlength=\"80\" autocomplete=\"off\" disabled></label><label><input type=\"checkbox\" data-catalog-active disabled> Active choice</label><label><input type=\"checkbox\" data-catalog-confirm disabled> I confirm this exact catalog change. Existing subscriber preferences and marketing consent must remain unchanged.</label><button type=\"button\" class=\"gold\" data-catalog-save disabled>Save catalog change</button><p data-catalog-status role=\"status\" aria-live=\"polite\"></p></div></section>\n<section id=\"module-consent\" class=\"module-panel\" data-module-panel=\"consent\" data-reader=\"consent\" hidden aria-labelledby=\"heading-consent\"><p class=\"eyebrow\">Consent history</p><h3 id=\"heading-consent\">Consent and withdrawal records</h3><p>Open a contact's chronological consent history. Original records cannot be edited here.</p><button type=\"button\" class=\"secondary\" data-load>Load / refresh records</button><p class=\"muted\" data-read-status role=\"status\" aria-live=\"polite\">Select Load records to view this page.</p><div class=\"records\" data-records></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-next hidden>Next page</button></div></section>\n<section id=\"module-suppressions\" class=\"module-panel\" data-module-panel=\"suppressions\" data-reader=\"suppressions\" hidden aria-labelledby=\"heading-suppressions\"><p class=\"eyebrow\">Suppressions</p><h3 id=\"heading-suppressions\">Unsubscribed or blocked contact methods</h3><p>Review recorded suppression reasons and whether they remain active. No unblock or modification controls.</p><button type=\"button\" class=\"secondary\" data-load>Load / refresh records</button><p class=\"muted\" data-read-status role=\"status\" aria-live=\"polite\">Select Load records to view this page.</p><div class=\"records\" data-records></div><div class=\"record-pagination\"><button type=\"button\" class=\"secondary\" data-prev hidden>Previous page</button><button type=\"button\" class=\"secondary\" data-next hidden>Next page</button></div><div data-email-optout><h3>Record an email opt-out request</h3><p>Use this when someone contacts H.A.G. to withdraw marketing email. This does not send a message, create a subscriber, or change SMS consent.</p><label>Subscriber email address <input type=\"email\" data-email-optout-address maxlength=\"254\" autocomplete=\"off\"></label><label><input type=\"checkbox\" data-email-optout-confirm> I have received a request to withdraw all marketing email for this address.</label><button type=\"button\" class=\"secondary\" data-email-optout-submit>Record email withdrawal</button><p role=\"status\" aria-live=\"polite\" data-email-optout-status></p></div></section>\n<section id=\"module-email\" class=\"module-panel\" data-module-panel=\"email\" hidden aria-labelledby=\"heading-email\"><p class=\"eyebrow\">Email campaigns</p><h3 id=\"heading-email\">Email Campaign Center</h3><p>Prepare subscriber updates, review the eligible audience and authorize email delivery. Refresh campaign readiness before sending or scheduling.</p><div data-email-planning><h4>Email operations</h4><button type=\"button\" class=\"secondary\" data-plan-refresh>Refresh live status</button><p data-plan-overview-status role=\"status\" aria-live=\"polite\">Refresh live email status.</p><dl class=\"record-card\" data-plan-overview></dl><div class=\"plan-block\"><h4>Audience selection</h4><p>Match subscribers by their selected sports and update preferences. Suppressed or withdrawn contacts are excluded by the server.</p><button type=\"button\" class=\"secondary\" data-plan-catalog>Reload active sports</button><label>Sport<select data-plan-sport><option value=\"\">Organization-wide</option></select></label><label>Update type<select data-plan-update></select></label><button type=\"button\" class=\"secondary\" data-plan-add>Add audience rule</button><ul data-plan-rules></ul><button type=\"button\" class=\"secondary\" data-plan-count>Count eligible email contacts</button><p data-plan-count-result aria-live=\"polite\"></p></div><div class=\"plan-block\"><h4>Private announcements</h4><p>Save drafts in H.A.G. Administration. Fresh administrator verification is required. Drafts cannot send email.</p><button type=\"button\" class=\"secondary\" data-plan-list>Load / reconcile drafts</button><div class=\"plan-drafts\" data-plan-drafts></div><button type=\"button\" class=\"secondary\" data-plan-new>New draft</button><label>Subject<input data-plan-subject maxlength=\"150\" autocomplete=\"off\"></label><label>Announcement<textarea data-plan-body maxlength=\"10000\" rows=\"8\"></textarea></label><div class=\"cms-actions\"><button type=\"button\" class=\"gold\" data-plan-save>Save private draft</button><button type=\"button\" class=\"secondary\" data-plan-preview>Preview email</button></div><p data-plan-status role=\"status\" aria-live=\"polite\"></p><pre class=\"plan-preview\" data-plan-preview-text></pre></div><div class=\"plan-block\"><h4>Audience review and internal approval</h4><p>Review a saved revision and freeze the currently eligible audience. Changes in consent or preferences invalidate the matching count. Internal approval is not permission to send.</p><div class=\"cms-actions\"><button type=\"button\" class=\"secondary\" data-plan-review-status>Refresh review status</button><button type=\"button\" class=\"secondary\" data-plan-review>Review and freeze audience</button><button type=\"button\" class=\"secondary\" data-plan-revoke>Revoke internal review</button></div><label><input type=\"checkbox\" data-plan-approve-confirm> I approve this exact draft and reviewed audience for internal planning only.</label><button type=\"button\" class=\"gold\" data-plan-approve>Approve reviewed draft — no send</button><p role=\"status\" aria-live=\"polite\" data-plan-review-result>Save the draft, then review its audience.</p></div><div class=\"plan-block\"><h4>Delivery date planning</h4><p>Save an intended delivery date in Central Time. Saving a date alone creates a private plan, not an executable schedule. After approval and a current readiness check, choose Schedule Delivery to authorize the reviewed campaign.</p><label>Planned date and time (Central Time)<input type=\"datetime-local\" data-plan-schedule-date></label><div class=\"cms-actions\"><button type=\"button\" class=\"secondary\" data-plan-schedule-status>Refresh schedule and report</button><button type=\"button\" class=\"gold\" data-plan-schedule-save>Save planned date</button><button type=\"button\" class=\"secondary\" data-plan-schedule-cancel>Cancel planned date</button></div><p role=\"status\" aria-live=\"polite\" data-plan-schedule-result>No current approved schedule plan.</p><h4>Campaign delivery report</h4><p data-plan-delivery-report aria-live=\"polite\">No current campaign report.</p></div><div class=\"plan-block\"><h4>Authorize campaign delivery</h4><p>Only an independently released campaign system can authorize real delivery. Send Now makes the approved campaign due for the next automatic check. Schedule Delivery uses the saved Central Time date. Neither guarantees inbox delivery.</p><button type=\"button\" class=\"secondary\" data-plan-ops-refresh>Refresh campaign readiness and history</button><label><input type=\"checkbox\" data-plan-delivery-confirm disabled> I authorize delivery to the exact reviewed email audience, subject to current consent and quotas.</label><div class=\"cms-actions\"><button type=\"button\" class=\"gold\" data-plan-send-now disabled>Send Now</button><button type=\"button\" class=\"gold\" data-plan-schedule-delivery disabled>Schedule Delivery</button></div><p data-plan-ops-result role=\"status\" aria-live=\"polite\">Refresh campaign delivery status.</p><h4>Campaign history</h4><p>Gmail acceptance is not an inbox delivery receipt. Held messages are not automatically resent.</p><div class=\"plan-drafts\" data-plan-history></div><h4>Emergency email campaign shutdown</h4><p>Stops future campaign sending and cancels waiting and not-yet-started email jobs. Already-started messages may still arrive. Welcome emails, subscriptions and SMS are unaffected. Re-enabling delivery requires a separate release review.</p><label><input type=\"checkbox\" data-plan-stop-confirm> I confirm emergency campaign shutdown.</label><button type=\"button\" class=\"secondary\" data-plan-stop disabled>Stop Email Campaigns</button></div><p class=\"module-status\">Campaign delivery is controlled by live readiness, consent, quotas and explicit authorization. Refresh status to verify availability.</p></div></section>\n<section id=\"module-sms\" class=\"module-panel\" data-module-panel=\"sms\" hidden aria-labelledby=\"heading-sms\"><p class=\"eyebrow\">SMS campaigns</p><h3 id=\"heading-sms\">Inactive — Delivery Not Enabled</h3><p>Campaign drafting, audience review, consent and suppression checks, approval and delivery tracking are planned. No provider connected; sending is disabled.</p><p class=\"module-status\">No campaign creation, scheduling or sending available.</p></section>\n<section id=\"module-assistant\" class=\"module-panel\" data-module-panel=\"assistant\" hidden aria-labelledby=\"heading-assistant\"><p class=\"eyebrow\">Phase 4 — Ask H.A.G.</p><h3 id=\"heading-assistant\">AI Assistant Center</h3><div data-assistant-admin><p>Private test controls and public AI release status. Public access depends on separate release safeguards. The existing published CMS remains the source for event and sponsorship information. No private contact or athlete records are used.</p><div class=\"plan-block\"><h4>Hosted pilot and usage</h4><p data-assistant-status role=\"status\" aria-live=\"polite\">Refresh verified private pilot status.</p><p data-assistant-report aria-live=\"polite\"></p><button type=\"button\" class=\"secondary\" data-assistant-refresh disabled>Refresh verified status</button></div><div class=\"plan-block\"><h4>Public AI configuration</h4><p data-assistant-public-status role=\"status\">Refresh public configuration.</p><p>Public and private inference share the existing budget and durable emergency stop. Configuration status is not proof of successful public model execution.</p><button type=\"button\" class=\"secondary\" data-assistant-public-refresh disabled>Refresh public status</button></div><div class=\"plan-block\"><h4>Public-path acceptance (owner only)</h4><p>Choose one of the three composition scenarios in the synthetic test lab. This uses real Turnstile and a short-lived signed test ticket; no public launch or visitor data. Cloudflare may process device and network signals.</p><label><input type=\"checkbox\" data-assistant-accept-consent> I am an adult and agree to this synthetic bot verification and AI test.</label><div data-assistant-accept-challenge></div><button type=\"button\" class=\"secondary\" data-assistant-acceptance disabled>Run public-path acceptance</button><pre class=\"plan-preview\" data-assistant-accept-output aria-live=\"polite\"></pre></div><div class=\"plan-block\"><h4>Synthetic test lab</h4><label>Test scenario<select data-assistant-case></select></label><p data-assistant-question></p><button type=\"button\" class=\"secondary\" data-assistant-test disabled>Run private model test</button><pre class=\"plan-preview\" data-assistant-result aria-live=\"polite\"></pre><p>Only fixed synthetic scenarios are admitted. Do not enter real visitor information. This temporary inference window ends December 2, 2026 at 9:00 p.m. Central. A model-selected result confirms hosted model selection; a guide result is not proof of model inference.</p></div><div class=\"plan-block\"><h4>Emergency shutdown</h4><p>Stops new model reservations. Previously reserved requests may finish. Restoring availability requires separate release review.</p><label><input type=\"checkbox\" data-assistant-confirm disabled> I confirm stopping new shared AI inference reservations.</label><button type=\"button\" class=\"secondary\" data-assistant-stop disabled>Stop AI inference</button></div><div class=\"plan-block\"><h4>Knowledge management</h4><p>Manage approved event and sponsor information through the existing CMS. Assistant-specific approved answers will be reviewed separately.</p><button type=\"button\" class=\"secondary\" data-cms-open=\"events\">Manage events</button><button type=\"button\" class=\"secondary\" data-cms-open=\"sponsors\">Manage sponsors</button></div></div></section>\n<section id=\"module-mobile\" class=\"module-panel\" data-module-panel=\"mobile\" hidden aria-labelledby=\"heading-mobile\"><p class=\"eyebrow\">Mobile app</p><h3 id=\"heading-mobile\">Inactive — Future Integration</h3><p>The dashboard is being designed for future shared website and mobile app content. App development, backend connections and push notifications are deferred.</p><p class=\"module-status\">No app connection or publishing enabled.</p></section>\n<section id=\"module-analytics\" class=\"module-panel\" data-module-panel=\"analytics\" hidden aria-labelledby=\"heading-analytics\"><p class=\"eyebrow\">Phase 5</p><h3 id=\"heading-analytics\">Analytics &amp; Performance</h3><div data-analytics><p>Compare two 28-day periods using aggregate totals only. Source date ranges must match the report; do not enter names, URLs, search queries or other personal data. Figures are not stored or sent to analytics services. Blank means unavailable.</p><div class=\"plan-block\"><h4>Live email audience snapshot</h4><button type=\"button\" class=\"secondary\" data-analytics-load>Refresh authorized count</button><p data-analytics-active role=\"status\" aria-live=\"polite\">Unavailable</p></div><form><label for=\"analytics-end\">Last complete day of report</label><input type=\"date\" id=\"analytics-end\" data-analytics-end required><div data-analytics-fields></div><div class=\"cms-actions\"><button type=\"submit\" class=\"gold\">Compare aggregate totals</button><button type=\"button\" class=\"secondary\" data-analytics-clear>Clear report</button></div></form><p data-analytics-status role=\"status\" aria-live=\"polite\">Awaiting aggregate data.</p><div data-analytics-output></div><p class=\"muted\">Website traffic, Google search, Formspree inquiries and accepted registrations use different coverage and definitions. No cross-source visitor conversion rates are inferred. This module uses existing administrative access and does not enable any messaging.</p></div></section>\n<section id=\"module-security\" class=\"module-panel\" data-module-panel=\"security\" hidden aria-labelledby=\"heading-security\"><p class=\"eyebrow\">Security</p><h3 id=\"heading-security\">Account and access</h3><p>Use your existing approved passkey or password and authenticator. New passkeys require separate approval.</p><p class=\"muted\">Credential management remains subject to the existing server-side access checks and enrollment restrictions.</p><div data-gmail-controls><h3>Gmail connection</h3><p class=\"muted\">Manage the existing Gmail authorization. Welcome and access email delivery is reported in Email Campaigns. Bulk campaign and SMS delivery are independently gated. Sign in freshly before connecting or disconnecting.</p><p data-gmail-status role=\"status\" aria-live=\"polite\">Check connection status.</p><p data-gmail-notice role=\"alert\"></p><button type=\"button\" class=\"secondary\" data-gmail-action=\"status\" disabled>Refresh connection status</button><button type=\"button\" class=\"secondary\" data-gmail-action=\"prepare\" disabled>Connect Gmail</button><button type=\"button\" class=\"secondary\" data-gmail-action=\"disconnect\" disabled>Disconnect Gmail</button></div></section></div></div>\n<section class=\"account-tools\" aria-labelledby=\"account-heading\"><h3 id=\"account-heading\">Account tools</h3><button id=\"register-passkey\" class=\"blue\" type=\"button\" hidden>Register Face ID, Touch ID or passkey</button><p class=\"muted\">New passkeys require a password-and-authenticator session and separate administrator approval. Keep your authenticator for backup.</p></section>\n</div>\n<button id=\"signout\" type=\"button\" class=\"secondary\" hidden>Sign out</button>\n<details><summary>Need account recovery?</summary><p>Use a previously enrolled authenticator or a backed-up Apple Passwords verification code. If unavailable, contact the authorized H.A.G. Supabase organization owner through a known private channel. The owner must verify identity, disable access and revoke compromised sessions or factors before re-enrollment. Never send passwords, setup keys or codes by email or text.</p><p>There is no self-service MFA bypass or public password-reset form.</p></details>\n</section><p class=\"footer\">Heartland Athletics Group LLC · Secure administration</p>\n</main>\n</body></html>";
const root=adminTemplate.content.querySelector("#authorized-panel");
if(!root){console.log("Reviewed administrator layout unavailable.");return;}
root.hidden=true;
for(const section of root.querySelectorAll("[data-module-panel]"))if(!["overview","inquiries"].includes(section.dataset.modulePanel))section.remove();
for(const b of root.querySelectorAll("[data-module]"))if(!["overview","inquiries"].includes(b.dataset.module))b.remove();
for(const n of root.querySelectorAll("img,iframe,script,link,form"))n.remove();
for(const n of root.querySelectorAll("[data-record-search],[data-record-prev],[data-record-next],[data-record-report-load],[data-load],[data-prev],[data-next]"))n.disabled=true;
shadow.append(el("h3","Authenticated inquiry link — local preview"),root);
document.body.prepend(host);
observer=new MutationObserver(()=>{if(!stillAllowed())cleanup();});observer.observe(live,{attributes:true,attributeFilter:["hidden"]});
window.addEventListener("pagehide",cleanup,{once:true});
dashboard.attachDashboard(root);
controls=records.attachRecordOperations(root,{nativeLookupEnabled:true,allowed:stillAllowed,rpc:async(name,args)=>{
 if(name!=="hag_native_inquiry_lookup"||args?.p_id!==REF)throw Error("Preview is read-only and fixed-record only");
 liveLookups++;
 return json("/rest/v1/rpc/hag_native_inquiry_lookup",{method:"POST",body:JSON.stringify({p_id:REF})});
}});
if(location.hash!=="#inquiry="+REF){cleanup();console.log("Reference changed; reopen the accepted inquiry link.");return;}
root.hidden=false;
const mounted=await site.attachInquirySite(scopedDoc,window,{enabled:true,siteKey:"0x4AAAAAAGoMQPTbzMhGeQZl"});
const values={name:"Preview Fixture",email:"fixture@example.invalid",phone:"",interest:"General question",message:"Local preview only. No inquiry sent."};
if(mounted)for(const [k,v] of Object.entries(values))form.elements.namedItem(k).value=v;
for(let i=0;i<80&&stillAllowed()&&location.hash;i++)await new Promise(r=>setTimeout(r,100));
const linkPassed=stillAllowed()&&liveLookups>=1&&location.hash===""&&root.textContent.includes("H.A.G. Owner Acceptance Test")&&!root.querySelector('[data-module-panel="inquiries"]').hidden;
if(!stillAllowed()){cleanup();return;}
result.textContent="Direct inquiry link: "+(linkPassed?"PASS":"NOT CONFIRMED")+" | Contact widget mount: "+(mounted?"PASS":"NOT CONFIRMED")+". Resize using the browser device toolbar or reload in the chosen viewport.";
console.log({ownerLinkPassed:linkPassed,contactWidgetMounted:mounted,viewport:window.innerWidth,formWidth:Math.round(form.getBoundingClientRect().width),formNoOverflow:form.scrollWidth<=form.clientWidth+1});
probe.addEventListener("click",async()=>{
 if(!stillAllowed()||probe.disabled)return;probe.disabled=true;
 const outcomes=await Promise.allSettled(["hag-inquiries","hag-inquiry-worker"].map(slug=>fetch(BASE+"/functions/v1/"+slug,{method:"POST",mode:"no-cors",credentials:"omit",redirect:"error",cache:"no-store",headers:{"Content-Type":"text/plain"},body:"{}",signal:AbortSignal.timeout(12000)})));
 console.log({lockedProbeRequests:outcomes.map(x=>x.status==="fulfilled"?"sent; status opaque":"network error")});
 result.textContent+=" | Locked endpoint probes requested; server logs must confirm HTTP 503.";
});
host.scrollIntoView();
})().catch(()=>console.log("Owner preview unavailable; reload and sign in again. No inquiry or notification sent by this helper."));
