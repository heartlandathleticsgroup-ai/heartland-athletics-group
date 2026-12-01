// Independent unpublished governance UI. No data export, messaging or account administration.
export const GOVERNANCE_RELEASE_ENABLED=false;
const uuid=x=>typeof x==="string"&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(x);
const integer=x=>Number.isSafeInteger(x)&&x>=0;
const categories=["access","correction","erasure","retention","other"],outcomes=["handled-externally","withdrawn","unable-to-verify"];
const friendly=x=>String(x).replaceAll("-"," ").replace(/^./,c=>c.toUpperCase());
export function handoffArgs(action,id,task,revision,target){
 if(!uuid(id)||!integer(revision)||revision===0||!(action==="offer"?uuid(task)&&uuid(target):["accept","decline","cancel"].includes(action)&&task===null&&target===null))throw Error("Invalid handoff");
 return {p_action:action,p_id:id,p_task:task,p_revision:revision,p_target:target,p_confirm:true};
}
export function caseHandoffArgs(action,id,caseId,revision,target){
 const a=handoffArgs(action,id,caseId,revision,target);
 return {p_action:a.p_action,p_id:a.p_id,p_case:a.p_task,p_revision:a.p_revision,p_target:a.p_target,p_confirm:true};
}
export function caseArgs(action,id,contact,category,revision,state,outcome){
 if(!uuid(id)||!integer(revision)||!(action==="create"?uuid(contact)&&categories.includes(category)&&revision===0&&state==="received"&&outcome===null:action==="advance"&&contact===null&&category===null&&revision>0&&(["identity-reviewed","in-review"].includes(state)&&outcome===null||state==="closed"&&outcomes.includes(outcome))))throw Error("Invalid case");
 return {p_action:action,p_id:id,p_contact:contact,p_category:category,p_revision:revision,p_state:state,p_outcome:outcome,p_confirm:true};
}
export function parseGovernance(view,p){
 if(p?.version!==1||p.view!==view)throw Error("Invalid response");
 if(view==="summary"){const s=p.summary;if(!s||!["incomingOffers","outgoingOffers","openPrivacyCases","incomingCaseOffers","outgoingCaseOffers","staleOutgoingOffers","myOpenTasks","myAssignedInquiries","inactiveOwnerTasks","inactiveOwnerCases","inactiveOwnerInquiries"].every(k=>integer(s[k])))throw Error("Invalid summary");return s;}
 if(!["administrators","handoffs","cases","case-history","case-handoffs"].includes(view)||!Array.isArray(p.rows)||p.rows.length>51)throw Error("Invalid page");
 for(const x of p.rows){
  if(!x||typeof x!=="object"||view!=="case-history"&&!uuid(x.id))throw Error("Invalid record");
  if(view==="administrators"&&(typeof x.account_label!=="string"||!x.account_label||x.account_label.length>320))throw Error("Invalid administrator label");
  if(view==="case-handoffs"&&(!integer(x.case_revision)||x.case_revision<1||!["incoming","outgoing"].includes(x.direction)||!["offered","accepted","declined","cancelled"].includes(x.state)||typeof x.current!=="boolean"||Object.hasOwn(x,"contact_id")||Object.hasOwn(x,"category")||Object.hasOwn(x,"case_id")))throw Error("Invalid private offer");
  if(view==="handoffs"&&(!uuid(x.task_id)||!integer(x.task_revision)||x.task_revision<1||!["incoming","outgoing"].includes(x.direction)||!["offered","accepted","declined","cancelled"].includes(x.state)||typeof x.current!=="boolean"))throw Error("Invalid offer");
  if(["cases","case-history"].includes(view)&&(!integer(x.revision)||x.revision<1||!["received","identity-reviewed","in-review","closed"].includes(x.state)||(x.state==="closed"?!outcomes.includes(x.outcome):x.outcome!==null)))throw Error("Invalid case state");
  if(view==="cases"&&(!uuid(x.contact_id)||!categories.includes(x.category)))throw Error("Invalid case identity");
 }
 return {rows:p.rows.slice(0,50),more:p.rows.length===51};
}
export function attachGovernance(root,{allowed,rpc,enabled=GOVERNANCE_RELEASE_ENABLED}){
 if(!root||!enabled)return {clear(){}};
 const doc=root.ownerDocument,sections=[];
 const el=(t,v)=>{const x=doc.createElement(t);if(v!==undefined)x.textContent=v;return x};
 const button=t=>{const b=el("button",t);b.type="button";b.className="secondary";return b};
 const field=(p,t,x)=>{const l=el("label",t);l.append(x);p.append(l);return x};
 const select=(p,t,values)=>{const x=el("select");for(const [v,label] of values){const o=el("option",label);o.value=v;x.append(o)}return field(p,t,x)};
 const input=(p,t)=>{const x=el("input");x.type="search";x.maxLength=150;x.autocomplete="off";return field(p,t,x)};
 const live=(s,n)=>allowed()&&!root.hidden&&!s.panel.hidden&&n===s.epoch;
 const read=(view,offset=0,id=null)=>rpc("hag_workspace_governance_read",{p_view:view,p_offset:offset,p_id:id});
 const value=x=>x==null?"—":typeof x==="boolean"?x?"Yes":"No":typeof x==="string"||typeof x==="number"?String(x):"—";
 const card=(row,fields)=>{const dl=el("dl");dl.className="record-card";for(const [k,t] of fields)dl.append(el("dt",t),el("dd",value(row[k])));return dl};
 function reset(s){s.epoch++;s.busy=false;s.out.replaceChildren();s.status.textContent="Load after fresh administrator verification.";s.load.disabled=false;s.prev.hidden=s.next.hidden=true;s.offset=0;if(s.search)s.search.value="";}
 function clear(){sections.forEach(reset);}
 function section(module,title,desc){
  const panel=root.querySelector('[data-module-panel="'+module+'"]');if(!panel)return null;
  const box=el("section");box.className="workspace-queue";const heading=el("h4",title);heading.tabIndex=-1;box.append(heading,el("p",desc));panel.append(box);
  const s={panel,box,epoch:0,busy:false,offset:0};sections.push(s);return s;
 }
 function controls(s,load){
  s.load=button("Load / refresh");s.prev=button("Previous page");s.next=button("Next page");s.status=el("p");s.status.setAttribute("role","status");s.status.setAttribute("aria-live","polite");s.out=el("div");s.out.className="records";s.box.append(s.load,s.status,s.out,s.prev,s.next);
  s.load.addEventListener("click",()=>void load(s,0));s.prev.addEventListener("click",()=>void load(s,s.offset-50));s.next.addEventListener("click",()=>void load(s,s.offset+50));reset(s);
 }
 function start(s){if(!live(s,s.epoch)||s.busy)return null;const n=++s.epoch;s.busy=true;s.load.disabled=true;s.out.replaceChildren();s.prev.hidden=s.next.hidden=true;s.status.textContent="Loading…";return n;}
 function finish(s,n){if(live(s,n)){s.busy=false;s.load.disabled=false;}}
 function page(s,p,offset){s.offset=offset;s.prev.hidden=offset===0;s.next.hidden=!p.more||offset>=100000;s.status.textContent=p.rows.length?"Matching records loaded.":"No matching records.";}
 async function write(s,n,name,args,expected){
  if(!live(s,n)||s.busy||!globalThis.confirm("Confirm this internal administrative action? No message, deletion or account change occurs."))return;
  s.busy=true;s.load.disabled=true;s.out.replaceChildren();s.status.textContent="Saving…";
  let v;try{v=await rpc(name,args)}catch{}if(!live(s,n))return;reset(s);
  s.status.textContent=v?.ok===true&&v.id===args.p_id&&expected(v)?"Saved. Refresh records.":"Not confirmed. Refresh records before retrying.";s.load.focus?.();
 }
 const quick=section("overview","Workspace navigation","Open existing modules without loading any private records.");
 if(quick){
  const links=el("div");links.className="workspace-metrics";for(const [id,label] of [["inquiries","Inquiry queue"],["contacts","Contacts and privacy cases"],["subscribers","Subscribers"],["consent","Consent evidence"],["suppressions","Suppressions"],["security","Operational diagnostics"]]){const b=button(label);b.addEventListener("click",()=>{if(allowed()&&!root.hidden){root.querySelector('[data-module="'+id+'"]')?.click();const p=root.querySelector('[data-module-panel="'+id+'"]');if(p&&!p.hidden){const h=p.querySelector("h3,h4");if(h){h.tabIndex=-1;h.focus();}}}});links.append(b);}quick.box.append(links);
  sections.pop(); // No private state or RPC in these links.
 }
 const offers=section("overview","Task delegation","Only the task owner can offer an open task. The recipient must separately accept with fresh verification. Confirm the eligible colleague’s verified account label before offering.");
 if(offers){
  controls(offers,async(s,offset)=>{
   const n=start(s);if(n===null)return;
   try{
    const p=parseGovernance("handoffs",await read("handoffs",offset));if(!live(s,n))return;
    for(const row of p.rows){
     const dl=card(row,[["direction","Direction"],["category","Task category at offer"],["due_on","Due date at offer"],["state","Decision"],["current","Still acceptable"]]),dd=el("dd");
     if(row.state==="offered")for(const action of row.direction==="outgoing"?["cancel"]:row.current?["accept","decline"]:["decline"]){
      const b=button(friendly(action));b.addEventListener("click",()=>void write(s,n,"hag_workspace_handoff_write",handoffArgs(action,row.id,null,row.task_revision,null),v=>v.state===({accept:"accepted",decline:"declined",cancel:"cancelled"}[action])));dd.append(b);
     }dl.append(el("dt","Decision controls"),dd);s.out.append(dl);
    }page(s,p,offset);
    if(offset===0){
     const tasks=await rpc("hag_admin_workspace_queue",{p_view:"tasks",p_query:"",p_state:"open",p_assignment:null,p_from:null,p_to:null,p_offset:0,p_id:null});if(!live(s,n))return;
     const admins=parseGovernance("administrators",await read("administrators"));if(!live(s,n))return;
     if(!Array.isArray(tasks?.rows)||tasks.version!==1||tasks.view!=="tasks"||tasks.rows.length>51||tasks.rows.some(t=>!uuid(t.id)||!integer(t.revision)||t.revision<1||t.state!=="open"))throw Error("Invalid task list");
     if(!tasks.rows.length||!admins.rows.length){s.out.append(el("p","No open tasks or eligible additional administrators."));return;}
     const group=el("div"),task=select(group,"My open task",tasks.rows.slice(0,50).map(t=>[t.id,t.category+" · "+t.due_on+" · "+t.id])),target=select(group,"Eligible recipient",admins.rows.map(a=>[a.id,a.account_label+" · "+a.id])),b=button("Offer task");
     b.addEventListener("click",()=>{const t=tasks.rows.find(x=>x.id===task.value);if(!live(s,n)||!t||!admins.rows.some(a=>a.id===target.value))return;void write(s,n,"hag_workspace_handoff_write",handoffArgs("offer",globalThis.crypto.randomUUID(),t.id,t.revision,target.value),v=>v.state==="offered")});group.append(b);s.out.append(group);
     if(tasks.rows.length===51||admins.more)s.out.append(el("p","Offer controls show the first 50 open tasks and eligible administrators."));
    }
   }catch{if(live(s,n))s.status.textContent="Delegation unavailable. Fresh verification may be required."}finally{finish(s,n)}
  });
 }
 const cases=section("contacts","Privacy request tracking","Owner-scoped case ledger. Records an external identity review and administrative outcome only. Does not verify identity, fulfill access requests, delete records or change consent.");
 if(cases){
  cases.search=input(cases.box,"Find existing contact by name or method");const find=button("Find contact for new case");cases.box.append(find);
  controls(cases,async(s,offset)=>{
   const n=start(s);if(n===null)return;try{
    const p=parseGovernance("cases",await read("cases",offset));if(!live(s,n))return;
    for(const row of p.rows){
     const dl=card(row,[["contact_id","Contact ID"],["category","Request category"],["state","Case status"],["outcome","Recorded outcome"],["revision","Revision"]]),dd=el("dd");
     const advance=(state,outcome,label)=>{const b=button(label);b.addEventListener("click",()=>void write(s,n,"hag_workspace_case_write",caseArgs("advance",row.id,null,null,row.revision,state,outcome),v=>v.revision===row.revision+1));dd.append(b)};
     if(row.state==="received")advance("identity-reviewed",null,"Record external identity review");
     if(row.state==="identity-reviewed")advance("in-review",null,"Start authorized review");
     if(row.state!=="closed"){advance("closed","withdrawn","Record withdrawal");advance("closed","unable-to-verify","Close — unable to verify");}
     if(row.state==="in-review")advance("closed","handled-externally","Record externally handled outcome");
     const history=button("View case audit");history.addEventListener("click",async()=>{if(!live(s,n)||s.busy)return;s.busy=true;try{const p=parseGovernance("case-history",await read("case-history",0,row.id));if(!live(s,n))return;for(const e of p.rows)dd.append(card(e,[["revision","Revision"],["actor","Administrator ID"],["state","Status"],["outcome","Outcome"],["recorded_at","Recorded"]]));if(p.more)dd.append(el("p","Latest 50 audit records shown."));history.disabled=true}catch{if(live(s,n))s.status.textContent="Audit unavailable."}finally{if(live(s,n))s.busy=false}});dd.append(history);dl.append(el("dt","Case controls"),dd);s.out.append(dl);
    }page(s,p,offset);
   }catch{if(live(s,n))s.status.textContent="Cases unavailable. Fresh verification may be required."}finally{finish(s,n)}
  });
  cases.search.addEventListener("input",()=>{const q=cases.search.value;reset(cases);cases.search.value=q});
  find.addEventListener("click",async()=>{
   const q=cases.search.value.trim();if(q.length<2||q.length>150||/[\x00-\x1f\x7f]/.test(q)){cases.status.textContent="Enter at least two characters.";return;}const n=start(cases);if(n===null)return;
   try{const p=await rpc("hag_admin_workspace_queue",{p_view:"contacts",p_query:q,p_state:"all",p_assignment:null,p_from:null,p_to:null,p_offset:0,p_id:null});if(!live(cases,n))return;if(p?.version!==1||p.view!=="contacts"||!Array.isArray(p.rows)||p.rows.length>51||p.rows.some(r=>!uuid(r.id)))throw Error("Invalid contacts");for(const row of p.rows.slice(0,50)){const dl=card(row,[["display_name","Existing contact"],["id","Contact ID"]]),dd=el("dd"),category=select(dd,"Request type",categories.map(c=>[c,friendly(c)])),b=button("Register private case");b.addEventListener("click",()=>void write(cases,n,"hag_workspace_case_write",caseArgs("create",globalThis.crypto.randomUUID(),row.id,category.value,0,"received",null),v=>v.revision===1));dd.append(b);dl.append(el("dt","New request"),dd);cases.out.append(dl);}cases.status.textContent=p.rows.length?"Select the exact existing contact. Refine search if needed.":"No matching contact.";}catch{if(live(cases,n))cases.status.textContent="Contact lookup unavailable."}finally{finish(cases,n)}
  });
 }
 const transfers=section("contacts","Privacy case reassignment","Two-party reassignment. Incoming offers contain no contact or request details until fresh verified acceptance. The recipient must repeat identity review.");
 if(transfers)controls(transfers,async(s,offset)=>{
  const n=start(s);if(n===null)return;
  try{
   const p=parseGovernance("case-handoffs",await read("case-handoffs",offset));if(!live(s,n))return;
   for(const row of p.rows){
    const dl=card(row,[["direction","Direction"],["state","Decision"],["current","Still acceptable"],["created_at","Offered"],["decided_at","Decided"]]),dd=el("dd");
    if(row.state==="offered")for(const action of row.direction==="outgoing"?["cancel"]:row.current?["accept","decline"]:["decline"]){
     const b=button(friendly(action)+" privacy case offer");
     b.addEventListener("click",()=>void write(s,n,"hag_workspace_case_handoff_write",caseHandoffArgs(action,row.id,null,row.case_revision,null),v=>v.state===({accept:"accepted",decline:"declined",cancel:"cancelled"}[action])));dd.append(b);
    }dl.append(el("dt","Decision controls"),dd);s.out.append(dl);
   }page(s,p,offset);
   if(offset===0){
    const owned=parseGovernance("cases",await read("cases"));if(!live(s,n))return;
    const admins=parseGovernance("administrators",await read("administrators"));if(!live(s,n))return;
    const open=owned.rows.filter(c=>c.state!=="closed");
    if(!open.length||!admins.rows.length){s.out.append(el("p","No open cases or eligible additional administrators on this page."));return;}
    const group=el("div"),choice=select(group,"My open privacy case",open.map(c=>[c.id,friendly(c.category)+" · "+c.id])),target=select(group,"Eligible recipient",admins.rows.map(a=>[a.id,a.account_label+" · "+a.id])),b=button("Offer privacy case");
    b.addEventListener("click",()=>{const c=open.find(x=>x.id===choice.value);if(!live(s,n)||!c||!admins.rows.some(a=>a.id===target.value))return;void write(s,n,"hag_workspace_case_handoff_write",caseHandoffArgs("offer",globalThis.crypto.randomUUID(),c.id,c.revision,target.value),v=>v.state==="offered")});group.append(b);s.out.append(group);
    if(owned.more||admins.more)s.out.append(el("p","Offer controls show open cases among the first 50 cases and first 50 eligible recipients."));
   }
  }catch{if(live(s,n))s.status.textContent="Case reassignment unavailable. Fresh verification may be required."}finally{finish(s,n)}
 });
 const summary=section("security","Governance workload","Personal case counts and task handoffs; no provider or privacy compliance determination.");
 if(summary)controls(summary,async(s)=>{const n=start(s);if(n===null)return;try{const p=parseGovernance("summary",await read("summary"));if(!live(s,n))return;const grid=el("div");grid.className="workspace-metrics";for(const [key,label] of [["incomingOffers","Acceptable incoming task offers"],["outgoingOffers","Pending outgoing offers"],["openPrivacyCases","My open privacy cases"],["incomingCaseOffers","Acceptable incoming case offers"],["outgoingCaseOffers","Pending outgoing case offers"],["staleOutgoingOffers","Stale outgoing offers — review or cancel"],["myOpenTasks","My open tasks"],["myAssignedInquiries","My open assigned inquiries"],["inactiveOwnerTasks","Open tasks with ineligible owners"],["inactiveOwnerCases","Open cases with ineligible owners"],["inactiveOwnerInquiries","Open inquiries with ineligible assignees"]]){const item=el("div");item.append(el("strong",String(p[key])),el("p",label));grid.append(item)}s.out.append(grid);s.status.textContent="Stored administrative workload. Ineligible-owner counts require an authorized offboarding or recovery review; no reassignment is performed."}catch{if(live(s,n))s.status.textContent="Summary unavailable."}finally{finish(s,n)}});
 for(const b of root.querySelectorAll("[data-module]"))b.addEventListener("click",clear);
 if(typeof MutationObserver==="function")for(const s of sections)new MutationObserver(()=>{if(s.panel.hidden||root.hidden)reset(s)}).observe(s.panel,{attributes:true,attributeFilter:["hidden"]});
 return {clear};
}
