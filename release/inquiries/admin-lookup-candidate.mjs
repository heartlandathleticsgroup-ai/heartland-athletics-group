// Optional module for existing inquiry panel, unmounted until release.
const id=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
export const NATIVE_INQUIRY_ADMIN_ENABLED=false;
// Fragment only: never transmit the record reference in URL queries or referrers.
export function inquiryReference(hash){
 const m=typeof hash==='string'&&/^#inquiry=([0-9a-f-]{36})$/.exec(hash);
 return m&&id(m[1])?m[1]:null;
}
export function parseInquiryDetail(v,reference){
 if(v===null)return null;
 if(!v||v.id!==reference||!id(v.id)||!["queued","held","accepted","expired"].includes(v.notification)||!["new","reviewing","contacted","resolved","archived"].includes(v.status)||["contact_name","contact_email","message","interest","created_at"].some(k=>typeof v[k]!=="string")||v.contact_phone!==null&&typeof v.contact_phone!=="string")throw Error("Invalid detail");
 return v;
}
export function attachNativeInquiryLookup(panel,{enabled=NATIVE_INQUIRY_ADMIN_ENABLED,allowed,rpc}={}){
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
