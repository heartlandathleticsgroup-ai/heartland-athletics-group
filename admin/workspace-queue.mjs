// Unpublished workspace queue UI. No provider or external communication actions.
export const QUEUE_RELEASE_ENABLED=false;
const uuid=x=>typeof x==="string"&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(x);
const date=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const count=x=>Number.isSafeInteger(x)&&x>=0;
const categories=["inquiry-followup","contact-review","operations-review","privacy-review"],priorities=["normal","high"];
export function queueArgs(view,query="",state=null,assignment=null,from=null,to=null,offset=0,id=null){
 if(typeof query!=="string"||query.length>150||/[\x00-\x1f\x7f]/.test(query)||!count(offset)||offset>100000||offset%50||(from===null)!==(to===null)||from!==null&&(!date(from)||!date(to)||from>to||Date.parse(to)-Date.parse(from)>365*86400000))throw Error("Invalid filter");
 const q=query.trim();
 if(view==="inquiries"){if(!["all","open","new","reviewing","contacted","resolved","archived"].includes(state)||!["all","mine","unassigned","another-admin"].includes(assignment)||id!==null)throw Error("Invalid inquiry filter");}
 else if(view==="tasks"){if(q||assignment!==null||id!==null||!["all","open","completed","cancelled","overdue"].includes(state))throw Error("Invalid task filter");}
 else if(view==="contacts"){if(q.length<2||assignment!==null||id!==null||from!==null||!["all","none","identity-review","privacy-review"].includes(state))throw Error("Invalid contact filter");}
 else if(["task-history","contact-history"].includes(view)){if(q||state!==null||assignment!==null||from!==null||!uuid(id))throw Error("Invalid history");}
 else if(view==="summary"){if(q||state!==null||assignment!==null||from!==null||id!==null||offset)throw Error("Invalid summary");}
 else throw Error("Invalid view");
 return {p_view:view,p_query:q,p_state:state,p_assignment:assignment,p_from:from,p_to:to,p_offset:offset,p_id:id};
}
export function taskArgs(action,id,revision,category,due,priority,inquiry,state){
 if(!uuid(id)||!count(revision)||!date(due)||!priorities.includes(priority))throw Error("Invalid task");
 if(action==="create"){if(revision||!categories.includes(category)||state!=="open"||(category==="inquiry-followup"? !uuid(inquiry):inquiry!==null))throw Error("Invalid create");}
 else if(action==="update"){if(!revision||category!==null||inquiry!==null||!["open","completed","cancelled"].includes(state))throw Error("Invalid update");}
 else throw Error("Invalid action");
 return {p_action:action,p_id:id,p_revision:revision,p_category:category,p_due:due,p_priority:priority,p_inquiry:inquiry,p_state:state,p_confirm:true};
}
export function privacyArgs(action,id,revision,state){
 if(!uuid(id)||!count(revision)||!(action==="restrict-note"?revision===0&&["privacy","incorrect","unnecessary"].includes(state):action==="contact-review"&&["none","identity-review","privacy-review"].includes(state)))throw Error("Invalid privacy action");
 return {p_action:action,p_id:id,p_revision:revision,p_state:state,p_confirm:true};
}
export function parseQueue(view,p){
 if(p?.version!==1||p.view!==view)throw Error("Invalid response");
 if(view==="summary"){const s=p.summary;if(!s||!["myOpenTasks","myOverdueTasks","myDueToday","myAssignedOpenInquiries","identityReviews","privacyReviews","restrictedNotes"].every(k=>count(s[k]))||!["welcomeByState","campaignByState"].every(k=>s[k]&&typeof s[k]==="object"&&!Array.isArray(s[k])&&Object.entries(s[k]).every(([key,v])=>/^[a-z:-]{1,80}$/.test(key)&&count(v))))throw Error("Invalid summary");return s;}
 if(!Array.isArray(p.rows)||p.rows.length>51||p.rows.some(v=>!v||typeof v!=="object"||Array.isArray(v)))throw Error("Invalid rows");
 for(const x of p.rows){if(["inquiries","tasks","contacts"].includes(view)&&!uuid(x.id))throw Error("Invalid id");if(["tasks","contacts"].includes(view)&&!count(x.revision))throw Error("Invalid revision");if(view==="tasks"&&(!date(x.due_on)||!priorities.includes(x.priority)||!categories.includes(x.category)||!["open","completed","cancelled"].includes(x.state)||typeof x.overdue!=="boolean"))throw Error("Invalid task");}
 return {rows:p.rows.slice(0,50),more:p.rows.length===51};
}
export function attachWorkspaceQueue(root,{allowed,rpc,enabled=QUEUE_RELEASE_ENABLED}){
 if(!root||!enabled)return {clear(){}};
 const d=root.ownerDocument,sections=[];
 const el=(t,v)=>{const x=d.createElement(t);if(v!==undefined)x.textContent=v;return x};
 const button=t=>{const b=el("button",t);b.type="button";b.className="secondary";return b};
 const field=(box,name,x)=>{const l=el("label",name);l.append(x);box.append(l);return x};
 const select=(box,name,values)=>{const s=el("select");for(const v of values){const o=el("option",v);o.value=v;s.append(o)}return field(box,name,s)};
 const input=(box,name,type)=>{const x=el("input");x.type=type;x.autocomplete="off";x.maxLength=150;return field(box,name,x)};
 const val=x=>x==null?"—":typeof x==="boolean"?x?"Yes":"No":typeof x==="string"||typeof x==="number"?String(x):"—";
 const card=(o,fields)=>{const dl=el("dl");dl.className="record-card";for(const [k,label] of fields)dl.append(el("dt",label),el("dd",val(o[k])));return dl};
 const live=(s,t)=>allowed()&&!root.hidden&&!s.panel.hidden&&s.epoch===t;
 function clear(s,reset=true){s.epoch++;s.busy=false;s.out.replaceChildren();s.status.textContent="Load after fresh administrator verification.";s.prev.hidden=s.next.hidden=true;s.offset=0;s.load.disabled=false;if(reset)for(const [control,v] of s.defaults)control.value=v;}
 async function write(s,t,name,args){if(!live(s,t)||s.busy||!globalThis.confirm("Save private administrative change? No message is sent."))return;s.busy=true;s.load.disabled=true;let result;try{result=await rpc(name,args)}catch{}if(!live(s,t))return;clear(s,false);s.status.textContent=result?.ok===true&&result.id===args.p_id&&result.revision===args.p_revision+1?"Saved. Reload to review.":"Not confirmed. Reload before retrying.";}
 function make(view,module,title,desc){
  const panel=root.querySelector('[data-module-panel="'+module+'"]');if(!panel)return;const box=el("section");box.className="workspace-queue";box.append(el("h4",title),el("p",desc));panel.append(box);
  const s={panel,view,epoch:0,offset:0,busy:false,defaults:[]};sections.push(s);
  if(view==="inquiries"||view==="contacts")s.query=input(box,"Search","search");
  if(view==="inquiries"){s.state=select(box,"Status",["open","all","new","reviewing","contacted","resolved","archived"]);s.assignment=select(box,"Assignment",["all","mine","unassigned","another-admin"]);}
  if(view==="tasks")s.state=select(box,"Task status",["open","overdue","all","completed","cancelled"]);
  if(view==="contacts")s.state=select(box,"Review status",["all","none","identity-review","privacy-review"]);
  if(["inquiries","tasks"].includes(view)){s.from=input(box,"From (Chicago date)","date");s.to=input(box,"Through (Chicago date)","date");}
  for(const [x,v] of [[s.query,""],[s.state,view==="contacts"?"all":"open"],[s.assignment,"all"],[s.from,""],[s.to,""]])if(x){s.defaults.push([x,v]);x.addEventListener("input",()=>clear(s,false));x.addEventListener("change",()=>clear(s,false));}
  if(view==="tasks"){
   const create=el("div"),category=select(create,"New personal task",categories.slice(1)),due=input(create,"Due date","date"),priority=select(create,"Priority",priorities),save=button("Create task");create.append(save);box.append(create);
   s.defaults.push([category,categories[1]],[due,""],[priority,"normal"]);
   save.addEventListener("click",()=>{try{void write(s,s.epoch,"hag_admin_workspace_task_write",taskArgs("create",globalThis.crypto.randomUUID(),0,category.value,due.value,priority.value,null,"open"))}catch{s.status.textContent="Choose a valid due date."}});
  }
  s.load=button("Load queue");s.prev=button("Previous page");s.next=button("Next page");s.status=el("p");s.status.setAttribute("role","status");s.out=el("div");s.out.className="records";box.append(s.load,s.status,s.out,s.prev,s.next);
  s.load.addEventListener("click",()=>void load(s,0));s.prev.addEventListener("click",()=>void load(s,s.offset-50));s.next.addEventListener("click",()=>void load(s,s.offset+50));clear(s);
 }
 async function load(s,offset){
  if(!live(s,s.epoch)||s.busy)return;let args;try{args=queueArgs(s.view,s.query?.value||"",s.state?.value||null,s.assignment?.value||null,s.from?.value||null,s.to?.value||null,offset)}catch{s.status.textContent="Invalid filters. Enter both dates or neither.";return;}
  clear(s,false);const t=s.epoch;s.busy=true;s.load.disabled=true;s.status.textContent="Loading…";
  try{const result=parseQueue(s.view,await rpc("hag_admin_workspace_queue",args));if(!live(s,t))return;
   if(s.view==="summary"){for(const [key,v] of Object.entries(result)){if(typeof v==="number")s.out.append(el("p",key+": "+v));else for(const [k,n] of Object.entries(v))s.out.append(el("p",key+" / "+k+": "+n));}s.status.textContent="Stored records only, not provider health or delivery proof.";return;}
   for(const row of result.rows){
    const dl=card(row,s.view==="inquiries"?[["contact_name","Name"],["topic_code","Category"],["status","Status"],["assignment","Assignment"],["created_at","Received"]]:s.view==="contacts"?[["display_name","Name"],["state","Review"],["methods","Contact methods"],["suppressed_methods","Suppressed methods"]]:[["category","Task"],["due_on","Due date"],["priority","Priority"],["state","State"],["overdue","Overdue"]]);const dd=el("dd");
    if(s.view==="inquiries"&&["new","reviewing","contacted"].includes(row.status)){const due=input(dd,"Follow-up due date","date"),b=button("Create my follow-up task");b.addEventListener("click",()=>{try{void write(s,t,"hag_admin_workspace_task_write",taskArgs("create",globalThis.crypto.randomUUID(),0,"inquiry-followup",due.value,"normal",row.id,"open"))}catch{s.status.textContent="Choose a valid due date."}});dd.append(b);}
    if(s.view==="tasks"&&row.state==="open"){const due=input(dd,"Due date","date");due.value=row.due_on;const priority=select(dd,"Priority",priorities);priority.value=row.priority;const state=select(dd,"State",["open","completed","cancelled"]),b=button("Save task");b.addEventListener("click",()=>{try{void write(s,t,"hag_admin_workspace_task_write",taskArgs("update",row.id,row.revision,null,due.value,priority.value,null,state.value))}catch{s.status.textContent="Invalid task."}});dd.append(b);}
    if(s.view==="contacts"){const state=select(dd,"Review flag",["none","identity-review","privacy-review"]);state.value=row.state;const b=button("Save review flag");b.addEventListener("click",()=>void write(s,t,"hag_admin_workspace_privacy_write",privacyArgs("contact-review",row.id,row.revision,state.value)));dd.append(b);}
    if(["contacts","tasks"].includes(s.view)){const b=button("Load audit history");b.addEventListener("click",async()=>{if(!live(s,t)||s.busy)return;s.busy=true;try{const view=s.view==="tasks"?"task-history":"contact-history",p=parseQueue(view,await rpc("hag_admin_workspace_queue",queueArgs(view,"",null,null,null,null,0,row.id)));if(live(s,t)){const h=el("div");for(const e of p.rows)h.append(card(e,[["revision","Revision"],["state","State"],["recorded_at","Recorded"]]));dd.append(h);b.disabled=true;if(p.more)h.append(el("p","Latest 50 events shown."));}}catch{if(live(s,t))s.status.textContent="Audit unavailable."}finally{if(live(s,t))s.busy=false}});dd.append(b);}
    dl.append(el("dt","Actions"),dd);s.out.append(dl);
   }s.offset=offset;s.prev.hidden=offset===0;s.next.hidden=!result.more||offset>=100000;s.status.textContent=result.rows.length?"Matching records loaded.":"No matching records.";
  }catch{if(live(s,t))s.status.textContent="Unavailable. Fresh verification may be required."}finally{if(live(s,t)){s.busy=false;s.load.disabled=false}}
 }
 make("inquiries","inquiries","Advanced inquiry queue","Filter by status, assignment and Chicago date. Create personal follow-ups.");
 make("tasks","overview","My administrative tasks","Private to your administrator account. No automated reminders or sends.");
 make("contacts","contacts","Contact review queue","Flags are internal only and never change identity or consent.");
 make("summary","security","Operational diagnostics","Aggregate stored queue states and administrative workload.");
 const reset=()=>sections.forEach(s=>clear(s));for(const b of root.querySelectorAll("[data-module]"))b.addEventListener("click",reset);return {clear:reset};
}
