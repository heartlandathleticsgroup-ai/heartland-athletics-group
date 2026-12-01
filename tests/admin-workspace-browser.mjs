import {attachAdminWorkspace,WORKSPACE_RELEASE_ENABLED} from "../admin/workspace.mjs";
import {attachWorkspaceQueue,QUEUE_RELEASE_ENABLED} from "../admin/workspace-queue.mjs";
import {attachDashboard,selectModule} from "../admin/dashboard.mjs";
import {attachGovernance,GOVERNANCE_RELEASE_ENABLED} from "../admin/workspace-governance.mjs";
const id="00000000-0000-4000-8000-000000000020", root=document.getElementById("authorized-panel"),result=document.getElementById("result");
const tick=()=>new Promise(r=>setTimeout(r,20));
const assert=(ok,message)=>{if(!ok)throw Error(message)};
if(!location.search){
 const results=new Map();
 for(const [name,width] of [["desktop",1120],["mobile",375]]){
  const f=document.createElement("iframe");f.width=String(width);f.height="900";f.title=name;f.src="?"+name;document.body.append(f);results.set(name,{frame:f,done:false});
 }
 addEventListener("message",e=>{if(e.origin!==location.origin)return;const entry=results.get(e.data?.name);if(!entry||e.source!==entry.frame.contentWindow)return;if(e.data.ok!==true){result.textContent="FAIL "+e.data.name+" "+e.data.error;return;}entry.done=true;if([...results.values()].every(x=>x.done)&&!result.textContent.startsWith("FAIL"))result.textContent="PASS_DESKTOP_MOBILE";});
}else{
 const name=location.search.slice(1);let allowed=true,delayed=null,pending=false,calls=0;
 const days=Array.from({length:30},(_,i)=>({day:new Date(Date.UTC(2026,10,i+1)).toISOString().slice(0,10),inquiries:1,sport_events:2}));
 async function rpc(r,a){
  calls++;
  if(r==="hag_admin_workspace_read"){
   if(a.p_view==="report")return {version:1,view:"report",rows:days};
   if(a.p_view==="consent"&&pending)return await new Promise(resolve=>delayed=resolve);
   return {version:1,view:a.p_view,rows:[]};
  }
  if(r==="hag_admin_workspace_queue"){
   if(a.p_view==="tasks")return {version:1,view:"tasks",rows:[{id,category:"inquiry-followup",due_on:"2026-12-01",priority:"normal",state:"open",revision:1,overdue:false,inquiry_topic:"general",inquiry_status:"new"}]};
   if(a.p_view==="inquiries")return {version:1,view:"inquiries",rows:[{id,contact_name:"Synthetic <img src=x onerror=alert(1)>",topic_code:"general",status:"new",assignment:"mine",created_at:"2026-12-01T00:00:00Z"}]};
   if(a.p_view==="summary")return {version:1,view:"summary",summary:{myOpenTasks:1,myOverdueTasks:0,myDueToday:1,myAssignedOpenInquiries:1,identityReviews:0,privacyReviews:0,restrictedNotes:0,welcomeByState:{accepted:2},campaignByState:{}}};
   return {version:1,view:a.p_view,rows:[]};
  }
  if(r==="hag_workspace_governance_read"){
   if(a.p_view==="handoffs")return {version:1,view:"handoffs",rows:[{id,task_id:id,task_revision:1,state:"offered",direction:"incoming",current:true,category:"inquiry-followup",due_on:"2026-12-01"}]};
   if(a.p_view==="administrators")return {version:1,view:"administrators",rows:[{id:"00000000-0000-4000-8000-000000000002",account_label:"fixture-admin@example.invalid"}]};
   if(a.p_view==="case-handoffs")return {version:1,view:"case-handoffs",rows:[{id,case_revision:1,state:"offered",direction:"incoming",current:true}]};
   if(a.p_view==="cases")return {version:1,view:"cases",rows:[{id,contact_id:id,category:"erasure",state:"received",revision:1,outcome:null}]};
   if(a.p_view==="summary")return {version:1,view:"summary",summary:{incomingOffers:1,outgoingOffers:0,openPrivacyCases:1,incomingCaseOffers:1,outgoingCaseOffers:0,staleOutgoingOffers:0,myOpenTasks:1,myAssignedInquiries:0,inactiveOwnerTasks:0,inactiveOwnerCases:0,inactiveOwnerInquiries:0}};
  }
  throw Error("Unexpected fixture route");
 }
 const panel=n=>root.querySelector('[data-module-panel="'+n+'"]');
 const section=(n,title)=>[...panel(n).querySelectorAll("section")].find(s=>s.querySelector("h4")?.textContent===title);
 const click=(s,label)=>{const b=[...s.querySelectorAll("button")].find(b=>b.textContent===label);assert(b,"Missing "+label);b.click()};
 const select=n=>{selectModule(root,n)};
 async function run(){
  assert(!WORKSPACE_RELEASE_ENABLED&&!QUEUE_RELEASE_ENABLED&&!GOVERNANCE_RELEASE_ENABLED,"Release lock");
  const before=root.textContent;attachAdminWorkspace(root,{allowed:()=>allowed,rpc});attachWorkspaceQueue(root,{allowed:()=>allowed,rpc});attachGovernance(root,{allowed:()=>allowed,rpc});assert(root.textContent===before&&calls===0,"Default disabled");
  attachDashboard(root);const w=attachAdminWorkspace(root,{allowed:()=>allowed,rpc,enabled:true}),q=attachWorkspaceQueue(root,{allowed:()=>allowed,rpc,enabled:true}),g=attachGovernance(root,{allowed:()=>allowed,rpc,enabled:true});
  root.hidden=false;await tick();
  const report=section("overview","30-day activity history");click(report,"Load / search");await tick();assert(report.querySelector("table tbody").rows.length===5,"Activity grouping");assert(report.textContent.includes("60"),"Event total");
  const tasks=section("overview","My administrative tasks");click(tasks,"Load queue");await tick();assert(tasks.textContent.includes("Linked inquiry topic")&&tasks.textContent.includes("general"),"Linked task context");
  const offers=section("overview","Task delegation");click(offers,"Load / refresh");await tick();assert(offers.textContent.includes("Incoming")||offers.textContent.includes("incoming"),"Handoff record");assert(offers.textContent.includes("Accept")&&offers.textContent.includes("Offer task"),"Handoff controls");
  const quick=section("overview","Workspace navigation");let focusedHeading=false;const destination=panel("contacts").querySelector("h3,h4");destination.addEventListener("focus",()=>{focusedHeading=true});click(quick,"Contacts and privacy cases");assert(!panel("contacts").hidden,"Quick navigation");assert(focusedHeading||document.activeElement===destination,"Quick navigation moves focus to destination heading");await tick();const cases=section("contacts","Privacy request tracking");click(cases,"Load / refresh");await tick();assert(cases.textContent.includes("Record external identity review")&&!cases.textContent.includes("Record externally handled outcome"),"Privacy transition controls");
  const transfers=section("contacts","Privacy case reassignment");click(transfers,"Load / refresh");await tick();assert(transfers.textContent.includes("Accept privacy case offer")&&transfers.textContent.includes("fixture-admin@example.invalid"),"Private case transfer and confirmed label");assert(!transfers.querySelector(".record-card").textContent.includes("erasure"),"No category in incoming offer");assert(transfers.querySelector('[role="status"]').getAttribute("aria-live")==="polite","Accessible status");
  select("inquiries");await tick();const inquiries=section("inquiries","Advanced inquiry queue");click(inquiries,"Load queue");await tick();assert(inquiries.textContent.includes("Synthetic <img")&&!inquiries.querySelector("img"),"Safe text");
  select("security");await tick();assert(!inquiries.textContent.includes("Synthetic"),"Programmatic navigation clears");const health=section("security","Operational diagnostics");click(health,"Refresh diagnostics");await tick();assert(health.textContent.includes("My open tasks"),"Human-readable diagnostics");
  select("consent");await tick();const consent=section("consent","Search both consent ledgers");consent.querySelector("input").value="Synthetic";pending=true;click(consent,"Load / search");await tick();assert(delayed,"Pending fixture request");allowed=false;w.clear();q.clear();g.clear();root.hidden=true;delayed({version:1,view:"consent",rows:[{display_name:"Private late response"}]});await tick();assert(!root.textContent.includes("Private late response")&&consent.querySelector("input").value==="","Stale response and input clearing");
  allowed=true;root.hidden=false;await tick();select("overview");await tick();click(report,"Load / search");await tick();
  const width=document.documentElement.clientWidth;assert(name==="mobile"?width<=375:width>=1000,"Viewport "+width);assert(document.documentElement.scrollWidth<=width+2,"Horizontal overflow");
 }
 try{await run();result.textContent="PASS "+name;parent.postMessage({name,ok:true},location.origin)}catch(e){result.textContent="FAIL "+e.message;parent.postMessage({name,ok:false,error:e.message},location.origin)}
}
