// Independent administrator operations candidate. Do not flip until backend and device acceptance.
export const OPERATIONS_RELEASE_ENABLED=false;
const columns=Object.freeze({
 contacts:[["display_name","Name"],["channel","Method"],["destination","Email / phone"],["adult_confirmed","Adult confirmed"],["verified_at","Verified"],["created_at","Created"]],
 inquiries:[["contact_name","Name"],["contact_email","Email"],["contact_phone","Phone"],["topic","Category"],["message","Message"],["source","Source"],["status","Intake status"],["triage_state","Internal triage"],["created_at","Received"]],
 subscribers:[["display_name","Name"],["destination","Email / phone"],["channel","Channel"],["topic","Legacy topic"],["status","Opt-in status"],["has_confirmation","Confirmation recorded"],["suppressed","Suppressed"],["created_at","Created"]],
 sports:[["display_name","Name"],["destination","Email / phone"],["channel","Channel"],["sports","Sports"],["update_types","Updates"],["status","Preference status"],["suppressed","Suppressed"],["revision","Revision"],["updated_at","Updated"]]
});
const reportFields=Object.freeze({
 contacts:"Contact records",contact_methods:"Contact methods",inquiries:"Stored inquiries",inquiries_new:"New inquiries",inquiries_in_progress:"In progress",inquiries_resolved:"Resolved",legacy_topic_opt_ins:"Legacy topic rows (all states)",sport_email_active_unsuppressed:"Active unsuppressed sport email methods",sport_sms_active_unsuppressed:"Active unsuppressed sport SMS methods",sport_pending:"Pending sport preferences",sport_withdrawn:"Withdrawn sport preferences",active_suppression_records:"Active suppression records"
});
const states=["new","in-progress","resolved"];
const uuid=x=>typeof x==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
export function operationArgs(view,query="",channel=null,offset=0){
 if(!Object.hasOwn(columns,view)&&view!=="report")throw Error("Invalid view");
 if(typeof query!=="string"||query.length>80||/[\x00-\x1f\x7f]/.test(query)||!Number.isSafeInteger(offset)||offset<0||offset>100000||offset%50!==0)throw Error("Invalid filters");
 if(channel!==null&&(!["sports","subscribers"].includes(view)||!["email","sms"].includes(channel)))throw Error("Invalid channel");
 if(view==="report"&&(query!==""||channel!==null||offset!==0))throw Error("Invalid report filter");
 return {p_view:view,p_query:query.trim(),p_channel:channel,p_offset:offset};
}
export function parseOperations(view,payload){
 if(payload?.version!==1)throw Error("Invalid response");
 if(view==="report"){
  const v=payload.report;
  if(!v||!Object.keys(reportFields).every(k=>Number.isSafeInteger(v[k])&&v[k]>=0)||v.inquiries_new+v.inquiries_in_progress+v.inquiries_resolved!==v.inquiries)throw Error("Invalid report");
  return Object.fromEntries(Object.keys(reportFields).map(k=>[k,v[k]]));
 }
 if(!Object.hasOwn(columns,view)||!Array.isArray(payload.rows)||payload.rows.length>51||payload.rows.some(r=>!r||typeof r!=="object"||Array.isArray(r)))throw Error("Invalid rows");
 if(view==="inquiries"&&payload.rows.some(r=>!uuid(r.id)||!states.includes(r.triage_state)||!Number.isSafeInteger(r.triage_revision)||r.triage_revision<0))throw Error("Invalid inquiry");
 if(view==="sports"&&payload.rows.some(r=>!uuid(r.method_id)||!["email","sms"].includes(r.channel)||!["active","pending","withdrawn"].includes(r.status)||typeof r.suppressed!=="boolean"||!Number.isSafeInteger(r.revision)||r.revision<1||!Array.isArray(r.sports)||r.sports.length>40||!Array.isArray(r.update_types)||r.update_types.length>9||[...r.sports,...r.update_types].some(x=>typeof x!=="string"||x.length>80)))throw Error("Invalid sport preferences");
 return {rows:payload.rows.slice(0,50),more:payload.rows.length===51};
}
export function triageArgs(row,state){
 if(!uuid(row?.id)||!Number.isSafeInteger(row.triage_revision)||row.triage_revision<0||!states.includes(row.triage_state)||!states.includes(state)||row.triage_state===state)throw Error("Invalid triage");
 return {p_id:row.id,p_revision:row.triage_revision,p_state:state};
}
export function operationValue(v){
 if(v===null||v===undefined)return "—";
 if(typeof v==="boolean")return v?"Yes":"No";
 if(Array.isArray(v)&&v.every(x=>typeof x==="string"))return v.length?v.join(", "):"None";
 return typeof v==="string"||typeof v==="number"?String(v):"—";
}
export function catalogArgs(code,label,active){
 if(typeof code!=="string"||!/^[a-z][a-z0-9-]{0,39}$/.test(code)||code==="all-sports"||typeof label!=="string"||label.trim().length<1||label.trim().length>80||/[\x00-\x1f\x7f]/.test(label)||typeof active!=="boolean")throw Error("Invalid sport");
 return {p_action:"save",p_code:code,p_label:label.trim(),p_active:active};
}
export function parseCatalog(rows){
 if(!Array.isArray(rows)||rows.length>40||rows.some(v=>!v||typeof v.code!=="string"||! /^[a-z][a-z0-9-]{0,39}$/.test(v.code)||typeof v.label!=="string"||!v.label.trim()||v.label.length>80||typeof v.active!=="boolean")||new Set(rows.map(v=>v.code)).size!==rows.length)throw Error("Invalid catalog");
 return rows;
}
export function attachOperations(root,{allowed,api}){
 if(!root||!api)return {clear(){}};
 const doc=root.ownerDocument,sections=[];
 let epoch=0;
 const el=(tag,text)=>{const n=doc.createElement(tag);if(text!==undefined)n.textContent=text;return n;};
 const button=text=>{const b=el("button",text);b.type="button";b.className="secondary";return b;};
 function current(s,t){return t===epoch&&allowed()&&!root.hidden&&!s.panel.hidden;}
 function clear(){
  epoch++;
  for(const s of sections){
   s.output.replaceChildren();s.status.textContent="Select Load to review private records.";
   s.query&&(s.query.value="");s.channel&&(s.channel.value="");s.offset=0;s.busy=false;s.previous.hidden=true;s.next.hidden=true;
   s.load.disabled=false;
  }
 }
 function make(view,module,title,description){
  const panel=root.querySelector('[data-module-panel="'+module+'"]');if(!panel)return;
  const box=el("section");box.append(el("h4",title),el("p",description));
  const s={view,panel,box,offset:0,busy:false};
  if(view!=="report"){
   const label=el("label","Search stored records");s.query=el("input");s.query.type="search";s.query.maxLength=80;s.query.autocomplete="off";label.append(s.query);box.append(label);
   if(["sports","subscribers"].includes(view)){
    const label=el("label","Channel");s.channel=el("select");
    for(const [value,name] of [["","All channels"],["email","Email"],["sms","SMS"]]){const o=el("option",name);o.value=value;s.channel.append(o);}label.append(s.channel);box.append(label);
   }
  }
  s.load=button("Load / search");s.previous=button("Previous page");s.next=button("Next page");
  s.status=el("p","Select Load to review private records.");s.status.setAttribute("role","status");s.status.setAttribute("aria-live","polite");
  s.output=el("div");s.output.className="records";s.previous.hidden=s.next.hidden=true;
  box.append(s.load,s.status,s.output,s.previous,s.next);panel.append(box);sections.push(s);
  s.load.addEventListener("click",()=>void load(s,0));s.previous.addEventListener("click",()=>void load(s,Math.max(0,s.offset-50)));s.next.addEventListener("click",()=>void load(s,s.offset+50));
  function invalidate(){epoch++;s.busy=false;s.load.disabled=false;s.output.replaceChildren();s.previous.hidden=s.next.hidden=true;s.status.textContent="Filters changed. Select Load to search.";}
  s.query?.addEventListener("input",invalidate);s.channel?.addEventListener("change",invalidate);
  return s;
 }
 async function load(s,offset){
  if(!allowed()||root.hidden||s.panel.hidden||s.busy)return;
  let args;try{args=operationArgs(s.view,s.query?.value||"",s.channel?.value||null,offset);}catch{s.status.textContent="Invalid search filters.";return;}
  const t=++epoch;s.busy=true;s.load.disabled=true;s.output.replaceChildren();s.previous.hidden=s.next.hidden=true;s.status.textContent="Loading private records…";
  try{
   const p=parseOperations(s.view,await api.read(args));if(!current(s,t))return;
   if(s.view==="report"){
    const dl=el("dl");dl.className="record-card";for(const [key,label] of Object.entries(reportFields))dl.append(el("dt",label),el("dd",String(p[key])));s.output.append(dl);
    s.status.textContent="Current stored-record snapshot. Not a delivery eligibility or billing report.";return;
   }
   for(const row of p.rows){
    const dl=el("dl");dl.className="record-card";for(const [key,label] of columns[s.view])dl.append(el("dt",label),el("dd",operationValue(row[key])));
    if(s.view==="inquiries"){
     const dd=el("dd"),label=el("label","Internal triage state"),select=el("select");
     for(const state of states){const o=el("option",state);o.value=state;select.append(o);}select.value=row.triage_state;label.append(select);
     const save=button("Save triage status");save.addEventListener("click",()=>void change(s,t,row,select.value,save));dd.append(label,save);dl.append(el("dt","Workflow"),dd);
    }
    s.output.append(dl);
   }
   s.offset=offset;s.previous.hidden=offset===0;s.next.hidden=!p.more||offset>=100000;
   s.status.textContent=p.rows.length?"Showing matching rows "+(offset+1)+"–"+(offset+p.rows.length)+(p.more?" · more available":""):"No matching stored records.";
  }catch{if(current(s,t))s.status.textContent="Records unavailable. Check your administrator session and try again.";}
  finally{if(current(s,t)){s.busy=false;s.load.disabled=false;}}
 }
 async function change(s,t,row,state,save){
  if(!current(s,t)||s.busy)return;
  let args;try{args=triageArgs(row,state);}catch{s.status.textContent="Select a different triage state.";return;}
  s.busy=true;s.load.disabled=true;save.disabled=true;s.status.textContent="Saving internal status…";
  let outcome;
  try{outcome=await api.triage(args);}catch{}
  if(!current(s,t))return;
  s.busy=false;s.load.disabled=false;s.output.replaceChildren();s.previous.hidden=s.next.hidden=true;
  const ok=outcome?.ok===true&&outcome.id===row.id&&outcome.state===state&&outcome.revision===row.triage_revision+1;
  s.status.textContent=ok?"Status saved. Reload to review the new revision. No message sent.":"Status uncertain or changed by another administrator. Reload before retrying.";
 }
 make("contacts","contacts","Search all stored contacts","Search name, email or phone across matching pages. Contact records are not marketing consent.");
 make("inquiries","inquiries","Inquiry work queue","Search stored inquiries and record internal triage. This does not access Formspree, reply to anyone or modify intake status.");
 make("subscribers","subscribers","Search legacy topic opt-ins","Search name, email, phone, topic or status. This is not the sport subscriber list.");
 make("sports","preferences","Search sport preferences","Review actual per-channel sport selections, update types and suppression. Staff cannot manufacture or expand subscriber consent.");
 make("report","overview","Administrative reporting","Aggregate counts from stored H.A.G. records only. Formspree remains separate. No messaging, exporting or billing.");
 // Separate sport catalog controls: never call campaign APIs.
 const panel=root.querySelector('[data-module-panel="preferences"]');
 if(panel&&api.catalog){
  const box=el("section"),status=el("p"),output=el("div"),loadCatalog=button("Load sport catalog"),save=button("Save catalog entry");
  status.setAttribute("role","status");const code=el("input"),label=el("input"),active=el("input");code.maxLength=40;label.maxLength=80;active.type="checkbox";
  for(const input of [code,label])input.autocomplete="off";
  const wrap=(name,input)=>{const l=el("label",name);l.append(input);return l;};
  box.append(el("h4","Sport catalog administration"),el("p","Catalog changes can affect subscribers who selected all current and future sports. They do not create consent or authorize delivery."),loadCatalog,status,output,wrap("Sport code",code),wrap("Sport label",label),wrap("Active",active),save);panel.append(box);
  let busy=false,catEpoch=0;
  const ready=t=>t===catEpoch&&allowed()&&!root.hidden&&!panel.hidden;
  function reset(){catEpoch++;busy=false;output.replaceChildren();code.value=label.value="";active.checked=false;status.textContent="Select Load to review the catalog.";loadCatalog.disabled=save.disabled=false;}
  async function catalog(action){
   if(!allowed()||root.hidden||panel.hidden||busy)return;
   let args;try{args=action==="save"?catalogArgs(code.value.trim(),label.value,active.checked):{p_action:"catalog"};}catch{status.textContent="Invalid catalog entry.";return;}
   if(action==="save"&&!globalThis.confirm("Save this sport catalog entry? No message will be sent."))return;
   const t=++catEpoch;busy=true;loadCatalog.disabled=save.disabled=true;output.replaceChildren();status.textContent="Loading catalog…";
   try{
    const result=await api.catalog(args);if(!ready(t))return;
    if(action==="save"&&result?.ok!==true)throw Error("Save not verified");
    const rows=parseCatalog(action==="save"?await api.catalog({p_action:"catalog"}):result);if(!ready(t))return;
    for(const row of rows){const b=button(row.label+(row.active?"":" (inactive)"));b.addEventListener("click",()=>{if(!ready(t)||busy)return;code.value=row.code;label.value=row.label;active.checked=row.active;});output.append(b);}
    status.textContent=action==="save"?"Catalog saved and reloaded. No message sent.":"Catalog loaded.";
   }catch{if(ready(t))status.textContent="Catalog unavailable or save uncertain. Reload before retrying.";}
   finally{if(ready(t)){busy=false;loadCatalog.disabled=save.disabled=false;}}
  }
  loadCatalog.addEventListener("click",()=>void catalog("catalog"));save.addEventListener("click",()=>void catalog("save"));
  root.querySelectorAll("[data-module]").forEach(b=>b.addEventListener("click",reset));
  reset();root.querySelectorAll("[data-module]").forEach(b=>b.addEventListener("click",clear));
  clear();return {clear(){reset();clear();}};
 }
 root.querySelectorAll("[data-module]").forEach(b=>b.addEventListener("click",clear));clear();return {clear};
}
