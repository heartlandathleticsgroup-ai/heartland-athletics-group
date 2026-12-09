import {attachSmsManualReview} from "./sms-manual-review.mjs?v=6sms1";
import {attachNativeInquiryLookup,NATIVE_INQUIRY_ADMIN_ENABLED,inquiryReference} from "./native-inquiry-lookup.mjs?v=6e-release1";
import {selectModule} from "./dashboard.mjs?v=cms2";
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
export function searchArgs(view,query,channel,offset){
 if(!Object.hasOwn(VIEWS,view)||typeof query!=="string"||query.trim().length<2||query.length>150||![null,"email","sms"].includes(channel)||view==="inquiries"&&channel!==null||!count(offset)||offset>100000||offset%50)throw Error("Invalid search");
 return {p_action:view,p_query:query.trim(),p_channel:channel,p_offset:offset};
}
export function parseSearch(v,view){
 if(!Object.hasOwn(VIEWS,view)||v?.ok!==true||v.version!==1||v.action!==view||!Array.isArray(v.rows)||v.rows.length>51||v.rows.some(r=>!r||typeof r!=="object"||Array.isArray(r)||view==="inquiries"&&(!uuid(r.id)||!STATES.includes(r.status))))throw Error("Invalid search response");
 return {rows:v.rows.slice(0,50),more:v.rows.length===51};
}
export function statusArgs(id,expected,status,confirm){
 if(!uuid(id)||!STATES.includes(expected)||!STATES.includes(status)||status===expected||confirm!==true)throw Error("Invalid status change");
 return {p_action:"inquiry-status",p_id:id,p_expected:expected,p_status:status,p_confirm:true};
}
export function parseReport(v){
 if(v?.ok!==true||v.version!==1||v.action!=="report"||!count(v.contacts)||!count(v.suppressedMethods)||!v.inquiries||typeof v.inquiries!=="object"||Array.isArray(v.inquiries)||Object.entries(v.inquiries).some(([k,n])=>!STATES.includes(k)||!count(n))||!Array.isArray(v.preferences)||v.preferences.length>6||v.preferences.some(r=>!["email","sms"].includes(r.channel)||!["active","pending","withdrawn"].includes(r.status)||!count(r.count))||!Array.isArray(v.sports)||v.sports.length>40||v.sports.some(r=>typeof r.code!=="string"||typeof r.label!=="string"||typeof r.active!=="boolean"||!count(r.explicit_email)||!count(r.explicit_sms))||!Array.isArray(v.updates)||v.updates.length>50||v.updates.some(r=>typeof r.code!=="string"||typeof r.label!=="string"||typeof r.scope!=="string"))throw Error("Invalid report");
 return v;
}
export function attachRecordOperations(root,{allowed,rpc,nativeLookupEnabled=NATIVE_INQUIRY_ADMIN_ENABLED}){
 let generation=0;
 const panels=Array.from(root.querySelectorAll("[data-record-operations]"));
 const report=root.querySelector("[data-record-report]");
 const live=s=>allowed()&&!root.hidden&&!s.closest("[data-module-panel]").hidden;
 const inquiryPanel=panels.find(s=>s.dataset.recordOperations==="inquiries");
 const nativeLookup=attachNativeInquiryLookup(inquiryPanel,{enabled:nativeLookupEnabled,allowed:()=>!!inquiryPanel&&live(inquiryPanel),rpc});
 const smsManualReview=attachSmsManualReview(root.querySelector('[data-module-panel="suppressions"]'),{enabled:true,allowed:()=>allowed()&&!root.hidden,rpc});
 const call=args=>{if(!allowed())throw Error("Access unavailable");return rpc("hag_admin_record_operations",args);};
 const node=(tag,t)=>{const x=document.createElement(tag);x.textContent=t;return x;};
 function clear(){
  generation++;nativeLookup.clear();smsManualReview.clear();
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
