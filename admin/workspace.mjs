// Unpublished independent admin workspace. No provider calls or consent mutations.
export const WORKSPACE_RELEASE_ENABLED=false;
const FIELDS=Object.freeze({
 consent:[["kind","Ledger"],["display_name","Name"],["destination","Method"],["channel","Channel"],["event_kind","Event"],["version","Version"],["wording","Recorded wording"],["selections","Recorded selections"],["source","Source"],["recorded_at","Recorded"]],
 suppressions:[["display_name","Name"],["destination","Method"],["channel","Channel"],["reason","Reason"],["active","Active"],["created_at","Recorded"]],
 contacts:[["display_name","Original contact name"],["internal_label","Internal label"],["revision","Label revision"],["created_at","Created"]],
 inquiries:[["contact_name","Name"],["topic_code","Category"],["status","Existing workflow status"],["assignment","Assignment"],["revision","Assignment revision"],["created_at","Received"]],
 "inquiry-history":[["kind","Event"],["actor","Administrator ID"],["detail","Details"],["recorded_at","Recorded"]],
 "contact-history":[["kind","Event"],["actor","Administrator ID"],["detail","Label"],["recorded_at","Recorded"]],
 report:[["day","Chicago date"],["inquiries","Inquiries received"],["sport_events","Sport consent ledger events"]]
});
const HEALTH={gmailEnabled:"Gmail delivery configuration enabled",welcomeRecords:"Welcome outbox records (all states)",campaignRecords:"Campaign queue records (all states)",campaignReviewRequired:"Campaign records flagged for review",activeEmailMethods:"Active unsuppressed email preference methods",activeSmsMethods:"Active unsuppressed SMS preference methods",unassignedOpenInquiries:"Unassigned open inquiries"};
const uuid=x=>typeof x==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const integer=x=>Number.isSafeInteger(x)&&x>=0;
const clean=x=>typeof x==="string"&&!/[\x00-\x1f\x7f]/.test(x);
const histories=["inquiry-history","contact-history"], aggregates=["report","health"];
export function summarizeActivity(rows){
 if(!Array.isArray(rows)||rows.length!==30)throw Error("Invalid activity window");
 let previous=null;const weeks=[];let inquiries=0,sportEvents=0;
 for(const [i,row] of rows.entries()){
  const date=typeof row.day==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(row.day)?Date.parse(row.day):NaN;
  if(!Number.isFinite(date)||new Date(date).toISOString().slice(0,10)!==row.day||previous!==null&&date-previous!==86400000||!integer(row.inquiries)||!integer(row.sport_events))throw Error("Invalid activity sequence");
  previous=date;inquiries+=row.inquiries;sportEvents+=row.sport_events;
  if(!Number.isSafeInteger(inquiries)||!Number.isSafeInteger(sportEvents))throw Error("Invalid activity totals");
  if(i%7===0)weeks.push({from:row.day,to:row.day,inquiries:0,sportEvents:0});
  const week=weeks.at(-1);week.to=row.day;week.inquiries+=row.inquiries;week.sportEvents+=row.sport_events;
 }
 return {from:rows[0].day,to:rows.at(-1).day,inquiries,sportEvents,weeks};
}
export function readArgs(view,query="",channel=null,offset=0,id=null){
 if(!Object.hasOwn(FIELDS,view)&&view!=="health")throw Error("Invalid view");
 if(!clean(query)||query.length>150||!integer(offset)||offset>100000||offset%50||![null,"email","sms"].includes(channel))throw Error("Invalid filter");
 const q=query.trim();
 if(histories.includes(view)){if(!uuid(id)||q||channel!==null)throw Error("Invalid history");}
 else if(aggregates.includes(view)){if(id!==null||q||channel!==null||offset!==0)throw Error("Invalid report");}
 else if(q.length<2||id!==null||channel!==null&&!["consent","suppressions"].includes(view))throw Error("Invalid search");
 return {p_view:view,p_query:q,p_channel:channel,p_offset:offset,p_id:id};
}
export function writeArgs(action,id,revision,text,request,confirmed){
 if(!uuid(id)||!integer(revision)||!clean(text)||confirmed!==true)throw Error("Invalid write");
 const t=text.trim();
 if(["claim","release"].includes(action)){if(t||request!==null)throw Error("Invalid assignment");}
 else if(action==="note"){if(revision!==0||!uuid(request)||!t||t.length>1000)throw Error("Invalid note");}
 else if(action==="label"){if(request!==null||t.length>120)throw Error("Invalid label");}
 else throw Error("Invalid action");
 return {p_action:action,p_id:id,p_revision:revision,p_text:t,p_request:request,p_confirm:true};
}
export function parseWorkspace(view,result){
 if(result?.version!==1||result.view!==view)throw Error("Invalid response");
 if(view==="health"){
  const h=result.health;if(!h||typeof h.gmailEnabled!=="boolean"||Object.keys(HEALTH).filter(k=>k!=="gmailEnabled").some(k=>!integer(h[k])))throw Error("Invalid health");
  return {health:h};
 }
 if(!Object.hasOwn(FIELDS,view)||!Array.isArray(result.rows)||result.rows.length>51||result.rows.some(r=>!r||typeof r!=="object"||Array.isArray(r)))throw Error("Invalid rows");
 for(const row of result.rows){
  if(["contacts","inquiries"].includes(view)&&(!uuid(row.id)||!integer(row.revision)))throw Error("Invalid identity");
  if(view==="contacts"&&(typeof row.internal_label!=="string"||row.internal_label.length>120))throw Error("Invalid label");
  if(view==="inquiries"&&!["unassigned","mine","another-admin"].includes(row.assignment))throw Error("Invalid assignment");
  if(view==="report"&&(!/^\d{4}-\d{2}-\d{2}$/.test(row.day)||!integer(row.inquiries)||!integer(row.sport_events)))throw Error("Invalid report");
 }
 if(view==="report")summarizeActivity(result.rows);
 return {rows:result.rows.slice(0,50),more:result.rows.length===51};
}
export function writeAccepted(args,result){
 return result?.ok===true&&result.id===args.p_id&&(args.p_action==="note"?result.request===args.p_request:result.revision===args.p_revision+1);
}
const value=v=>v==null?"—":typeof v==="boolean"?v?"Yes":"No":typeof v==="string"||typeof v==="number"?String(v):Array.isArray(v)&&v.every(x=>typeof x==="string")?v.join(", "):"—";
export function attachAdminWorkspace(root,{allowed,rpc,enabled=WORKSPACE_RELEASE_ENABLED}){
 if(!root||!enabled)return {clear(){}};
 const doc=root.ownerDocument,sections=[];
 const el=(tag,t)=>{const e=doc.createElement(tag);if(t!==undefined)e.textContent=t;return e;};
 const button=t=>{const b=el("button",t);b.type="button";b.className="secondary";return b;};
 const label=(t,input)=>{const l=el("label",t);l.append(input);return l;};
 const call=(name,args)=>{if(!allowed())throw Error("Access unavailable");return rpc(name,args);};
 const live=(s,t)=>allowed()&&!root.hidden&&!s.panel.hidden&&t===s.epoch;
 function reset(s,all=true){
  s.epoch++;s.busy=false;s.load.disabled=false;s.out.replaceChildren();s.history.replaceChildren();s.prev.hidden=s.next.hidden=true;s.offset=0;s.status.textContent="Load private records after fresh administrator verification.";
  if(all){if(s.query)s.query.value="";if(s.channel)s.channel.value="";}
 }
 function clear(){for(const s of sections)reset(s);}
 function make(view,module,title,description){
  const panel=root.querySelector('[data-module-panel="'+module+'"]');if(!panel)return;
  const box=el("section");box.className="workspace-queue";box.append(el("h4",title),el("p",description));const s={view,panel,epoch:0,busy:false,offset:0};
  if(!aggregates.includes(view)){
   s.query=el("input");s.query.type="search";s.query.maxLength=150;s.query.autocomplete="off";box.append(label("Search (at least two characters)",s.query));
   if(["consent","suppressions"].includes(view)){
    s.channel=el("select");for(const [v,t] of [["","All channels"],["email","Email"],["sms","SMS"]]){const o=el("option",t);o.value=v;s.channel.append(o);}box.append(label("Channel",s.channel));
   }
  }
  s.load=button("Load / search");s.prev=button("Previous page");s.next=button("Next page");s.status=el("p");s.status.setAttribute("role","status");s.status.setAttribute("aria-live","polite");s.out=el("div");s.out.className="records";s.history=el("div");
  box.append(s.load,s.status,s.out,s.prev,s.next,s.history);panel.append(box);sections.push(s);reset(s);
  s.query?.addEventListener("input",()=>reset(s,false));s.channel?.addEventListener("change",()=>reset(s,false));
  s.load.addEventListener("click",()=>void load(s,0));s.prev.addEventListener("click",()=>void load(s,Math.max(0,s.offset-50)));s.next.addEventListener("click",()=>void load(s,s.offset+50));
 }
 function card(view,row){
  const dl=el("dl");dl.className="record-card";for(const [k,n] of FIELDS[view])dl.append(el("dt",n),el("dd",value(row[k])));return dl;
 }
 async function load(s,offset){
  if(!live(s,s.epoch)||s.busy)return;
  let args;try{args=readArgs(s.view,s.query?.value||"",s.channel?.value||null,offset);}catch{s.status.textContent="Invalid search filters.";return;}
  reset(s,false);const t=s.epoch;s.busy=true;s.load.disabled=true;s.status.textContent="Loading…";
  try{
   const result=parseWorkspace(s.view,await call("hag_admin_workspace_read",args));if(!live(s,t))return;
   if(s.view==="health"){
    const dl=el("dl");dl.className="record-card";for(const [k,n] of Object.entries(HEALTH))dl.append(el("dt",n),el("dd",value(result.health[k])));s.out.append(dl);
    s.status.textContent="Stored configuration and queue snapshot only. Not provider availability or delivery proof.";return;
   }
   if(s.view==="report"){
    const a=summarizeActivity(result.rows),grid=el("div");grid.className="workspace-metrics";
    for(const [label,n] of [["Inquiries received",a.inquiries],["Sport consent ledger events",a.sportEvents]]){const item=el("div");item.append(el("strong",String(n)),el("p",label));grid.append(item);}
    s.out.append(el("p",a.from+" through "+a.to+" · Chicago dates · today may be partial"),grid);
    const table=el("table"),caption=el("caption","Activity by consecutive seven-day periods (last period may be shorter)"),head=el("thead"),tr=el("tr");
    for(const name of ["Period","Inquiries","Consent events"]){const th=el("th",name);th.setAttribute("scope","col");tr.append(th);}head.append(tr);const body=el("tbody");
    for(const w of a.weeks){const tr=el("tr");for(const v of [w.from+" – "+w.to,w.inquiries,w.sportEvents])tr.append(el("td",String(v)));body.append(tr);}
    table.append(caption,head,body);const details=el("details");details.append(el("summary","Show daily activity"));for(const row of result.rows)details.append(card("report",row));s.out.append(table,details);s.status.textContent="30-day activity totals; counts are events, not unique people or send eligibility.";return;
   }
   for(const row of result.rows){
    const dl=card(s.view,row);
    if(["contacts","inquiries"].includes(s.view)){
     const dd=el("dd"),history=button("View audit history");history.addEventListener("click",()=>void showHistory(s,t,row.id,0));dd.append(history);
     if(s.view==="contacts"){
      const input=el("input");input.maxLength=120;input.value=row.internal_label;input.autocomplete="off";const save=button("Save internal label");
      save.addEventListener("click",()=>void mutate(s,t,"label",row.id,row.revision,input.value,null));dd.append(label("Internal label (not a subscriber name)",input),save);
     }else{
      if(row.assignment==="mine"||(row.assignment==="unassigned"&&["new","reviewing","contacted"].includes(row.status))){const action=row.assignment==="mine"?"release":"claim",b=button(action==="claim"?"Assign to me":"Release my assignment");b.addEventListener("click",()=>void mutate(s,t,action,row.id,row.revision,"",null));dd.append(b);}
      const input=el("input");input.maxLength=1000;input.autocomplete="off";const save=button("Add private note");save.addEventListener("click",()=>void mutate(s,t,"note",row.id,0,input.value,globalThis.crypto.randomUUID()));dd.append(label("Note (no sensitive credentials or youth details)",input),save);
     }
     dl.append(el("dt","Private workflow"),dd);
    }
    s.out.append(dl);
   }
   s.offset=offset;s.prev.hidden=offset===0;s.next.hidden=!result.more||offset>=100000;s.status.textContent=result.rows.length?"Showing "+(offset+1)+"–"+(offset+result.rows.length)+(result.more?" · more available":""):"No matching records.";
  }catch{if(live(s,t))s.status.textContent="Unavailable. Fresh administrator verification may be required.";}
  finally{if(live(s,t)){s.busy=false;s.load.disabled=false;}}
 }
 async function showHistory(s,t,id,offset){
  if(!live(s,t)||s.busy)return;
  const view=s.view==="inquiries"?"inquiry-history":"contact-history";s.busy=true;s.load.disabled=true;s.history.replaceChildren(el("p","Loading audit history…"));
  try{
   const page=parseWorkspace(view,await call("hag_admin_workspace_read",readArgs(view,"",null,offset,id)));if(!live(s,t))return;
   s.history.replaceChildren(el("h4","Private audit history"));
   for(const row of page.rows){
    const dl=card(view,row);
    if(view==="inquiry-history"&&row.kind==="note"&&uuid(row.event_id)&&row.detail!=="[Restricted from routine review]"){
     const dd=el("dd"),reason=el("select");for(const v of ["privacy","incorrect","unnecessary"]){const o=el("option",v);o.value=v;reason.append(o);}
     const restrict=button("Restrict note visibility");restrict.addEventListener("click",async()=>{
      if(!currentRestriction()||!globalThis.confirm("Hide this note from routine review? Original evidence remains privately retained; this is not deletion."))return;
      s.busy=true;restrict.disabled=true;
      let response;try{response=await call("hag_admin_workspace_privacy_write",{p_action:"restrict-note",p_id:row.event_id,p_revision:0,p_state:reason.value,p_confirm:true});}catch{}
      if(!live(s,t))return;s.busy=false;s.history.replaceChildren(el("p",response?.ok===true&&response.id===row.event_id&&response.revision===1?"Note restricted. Reload audit history.":"Restriction not confirmed. Reload audit history."));
     });
     function currentRestriction(){return live(s,t)&&!s.busy;}
     dd.append(label("Restriction reason",reason),restrict);dl.append(el("dt","Privacy"),dd);
    }
    s.history.append(dl);
   }
   if(!page.rows.length)s.history.append(el("p","No audit events on this page."));
   if(offset>0){const b=button("Previous audit page");b.addEventListener("click",()=>void showHistory(s,t,id,offset-50));s.history.append(b);}
   if(page.more&&offset<100000){const b=button("Next audit page");b.addEventListener("click",()=>void showHistory(s,t,id,offset+50));s.history.append(b);}
  }catch{if(live(s,t))s.history.replaceChildren(el("p","Audit history unavailable."));}
  finally{if(live(s,t)){s.busy=false;s.load.disabled=false;}}
 }
 async function mutate(s,t,action,id,revision,text,request){
  if(!live(s,t)||s.busy)return;
  let args;try{args=writeArgs(action,id,revision,text,request,true);}catch{s.status.textContent="Invalid private workflow entry.";return;}
  if(!globalThis.confirm("Save this private administrative change? No email or SMS is sent."))return;
  s.busy=true;s.load.disabled=true;s.status.textContent="Saving…";
  let result;try{result=await call("hag_admin_workspace_write",args);}catch{}
  if(!live(s,t))return;
  reset(s,false);s.status.textContent=writeAccepted(args,result)?"Change recorded. Reload the search and review audit history.":"Outcome uncertain or record changed. Reload and review audit history before retrying.";
 }
 make("consent","consent","Search both consent ledgers","Read only. Legacy and sport events are separate evidence, not unique people.");
 make("suppressions","suppressions","Search suppression records","Read only. No unblock or consent restoration controls.");
 make("contacts","contacts","Internal contact labels","Add or correct a private administrative label without changing original contact identity, email, phone or consent.");
 make("inquiries","inquiries","Inquiry assignment and notes","Use the existing status workflow separately. Claim unassigned inquiries, release your own and record append-only notes.");
 make("report","overview","30-day activity history","Chicago-local calendar days. Counts are events, not unique subscribers or messages.");
 make("health","security","Operational health snapshot","Configuration and aggregate queue indicators only. No provider calls, activation or credentials.");
 for(const b of root.querySelectorAll("[data-module]"))b.addEventListener("click",clear);
 if(typeof MutationObserver==="function")for(const s of sections)new MutationObserver(()=>{if(s.panel.hidden||root.hidden)reset(s);}).observe(s.panel,{attributes:true,attributeFilter:["hidden"]});
 return {clear};
}
