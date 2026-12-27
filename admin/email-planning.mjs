// Email planning only. All authorization and consent checks remain on the server.
import {UPDATES,validTarget,parsePublicSportCatalog} from "../subscribe/sport-contract.mjs";
import {parseReview,parseSchedule,centralScheduleISO,centralLabel} from "./email-review-planning.mjs?v=1";
import {parseOperations,operationArgs} from "./email-campaign-operations.mjs?v=1";
const UUID=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const nonnegative=v=>Number.isSafeInteger(v)&&v>=0;
const countKeys=["activeEmailContacts","pending","expiredPending","accepted","reviewRequired","dailyLimit","monthlyLimit","dailyReserved","monthlyReserved"];
const boolKeys=["connected","deliveryEnabled","schedulerHealthy","campaignEnabled","smsEnabled"];
export function parseOverview(v){
 if(v?.version!==1||countKeys.some(k=>!nonnegative(v[k]))||boolKeys.some(k=>typeof v[k]!=="boolean")||v.expiredPending>v.pending||v.lastHeartbeat!==null&&(typeof v.lastHeartbeat!=="string"||!Number.isFinite(Date.parse(v.lastHeartbeat))))throw Error("Invalid overview");
 return Object.fromEntries(["version",...countKeys,...boolKeys,"lastHeartbeat"].map(k=>[k,v[k]]));
}
export function buildDraft({subject,body,targets},catalog){
 if(typeof subject!=="string"||!subject.trim()||subject.trim().length>150||/[\x00-\x1f\x7f]/.test(subject)||typeof body!=="string"||!body.trim()||body.trim().length>10000||!Array.isArray(targets)||targets.length<1||targets.length>30||targets.some(t=>!t||!validTarget({...t,channel:"email"},catalog))||new Set(targets.map(t=>JSON.stringify([t.sport,t.update]))).size!==targets.length)throw Error("Enter a subject, announcement and valid audience rules.");
 return {subject:subject.trim(),body:body.trim(),targets:targets.map(t=>({sport:t.sport,update:t.update})),channel:"email"};
}
export function createEmailPlanningApi({rpc,allowed}){
 const call=(name,args)=>{if(!allowed())throw Error("Access unavailable");return rpc(name,args);};
 return Object.freeze({
  overview:()=>call("hag_admin_email_overview",{}),
  catalog:async()=>{const v=await call("hag_sport_admin",{p_action:"catalog"});if(!Array.isArray(v)||v.length>40||v.some(r=>typeof r?.active!=="boolean"))throw Error("Invalid catalog");return parsePublicSportCatalog(v.filter(r=>r.active));},
  count:targets=>call("hag_sport_admin_count",{p_targets:targets,p_channel:"email"}),
  list:async()=>{const v=await call("hag_sport_admin_drafts",{p_action:"list"});if(!Array.isArray(v)||v.length>50)throw Error("Invalid drafts");const rows=v.filter(r=>r?.channel==="email");if(rows.some(r=>!UUID.test(r.id)||typeof r.subject!=="string"||!r.subject.trim()||r.subject.length>150||!Number.isSafeInteger(r.revision)||r.revision<1)||new Set(rows.map(r=>r.id)).size!==rows.length)throw Error("Invalid drafts");return rows;},
  read:id=>{if(!UUID.test(id))throw Error("Invalid ID");return call("hag_sport_admin_drafts",{p_action:"read",p_id:id});},
  save:(id,revision,draft)=>{if(!UUID.test(id)||!nonnegative(revision)||draft.channel!=="email")throw Error("Invalid draft");return call("hag_sport_admin_drafts",{p_action:"save",p_id:id,p_revision:revision,p_subject:draft.subject,p_body:draft.body,p_targets:draft.targets,p_channel:"email"});},
  review:(action,id,revision,reviewId=null)=>{if(!["status","review","approve","revoke"].includes(action)||!UUID.test(id)||!Number.isSafeInteger(revision)||revision<1||(["approve","revoke"].includes(action)?!UUID.test(reviewId):reviewId!==null))throw Error("Invalid review");return call("hag_sport_admin_campaign_review",{p_action:action,p_draft:id,p_revision:revision,p_review:reviewId});},
  schedule:(action,id,revision,reviewId,version=null,plannedFor=null)=>{if(!["status","plan","cancel"].includes(action)||!UUID.test(id)||!UUID.test(reviewId)||!Number.isSafeInteger(revision)||revision<1||action==="status"&&(version!==null||plannedFor!==null)||action!=="status"&&!nonnegative(version)||action==="plan"&&(typeof plannedFor!=="string"||!Number.isFinite(Date.parse(plannedFor)))||action==="cancel"&&plannedFor!==null)throw Error("Invalid schedule");return call("hag_admin_email_campaign_schedule",{p_action:action,p_draft:id,p_revision:revision,p_review:reviewId,p_plan_version:version,p_planned_for:plannedFor});},
  operations:(action,args)=>call("hag_admin_email_campaign_operations",operationArgs(action,args))
 });
}
export function attachEmailPlanning(root,{allowed,api,windowSeconds,publicSports,reverify}){
 const panel=root.querySelector("[data-email-planning]");if(!panel)return {clear(){}};
 const $=n=>panel.querySelector("[data-plan-"+n+"]"),doc=panel.ownerDocument;
 const buttonNames=["refresh","catalog","add","count","list","new","save","preview","review-status","review","approve","revoke","schedule-status","schedule-save","schedule-cancel"];
 let epoch=0,busy=false,catalog=[],rules=[],id=null,revision=0,uncertain=false,saved=null,review=null,plan=null,reviewUncertain=false,planUncertain=false,ops=null;
 const say=s=>{$("status").textContent=s;};
 const field=n=>$(n).value;
 const snapshot=()=>buildDraft({subject:field("subject"),body:field("body"),targets:rules},catalog.map(r=>r[0]));
 const fingerprint=v=>JSON.stringify(v);
 const option=(v,t)=>{const n=doc.createElement("option");n.value=v;n.textContent=t;return n;};
 let verifiedUntil=0,timer;
 const live=()=>allowed()&&!root.hidden&&!panel.closest("[data-module-panel]").hidden;
 function savedCurrent(){try{return !uncertain&&id!==null&&saved!==null&&saved===fingerprint(snapshot());}catch{return false;}}
 function resetReview(){$("delivery-confirm").checked=false;review=null;plan=null;reviewUncertain=false;planUncertain=false;$("approve-confirm").checked=false;$("schedule-date").value="";$("review-result").textContent="Save the draft, then review its audience.";$("schedule-result").textContent="No current approved schedule plan.";$("delivery-report").textContent="No current campaign report.";updateReviewControls();}
 function resetResults(){$("count-result").textContent="";$("preview-text").textContent="";resetReview();}
 function updateReviewControls(){const ready=!busy&&savedCurrent();$("review-status").disabled=!ready;$("review").disabled=!ready||reviewUncertain;$("approve").disabled=!ready||reviewUncertain||review?.canApprove!==true||!$("approve-confirm").checked;$("revoke").disabled=!ready||reviewUncertain||!review?.reviewId;$("approve-confirm").disabled=!ready||review?.canApprove!==true;$("schedule-status").disabled=!ready||!review?.reviewId||reviewUncertain;$("schedule-date").disabled=!ready||review?.state!=="approved"||!review?.audienceCurrent||plan?.deliveryAuthorized===true||!plan||!plan.audienceCurrent||planUncertain;$("schedule-save").disabled=$("schedule-date").disabled;$("schedule-cancel").disabled=!ready||!review?.reviewId||!["planned","past-due","stale"].includes(plan?.planState)||planUncertain||plan?.deliveryAuthorized===true;updateOpsControls();}
 function updateChoices(){
  const sport=field("sport")||null,prior=field("update"),codes=catalog.map(r=>r[0]);
  const list=UPDATES.filter(([update])=>validTarget({sport,update,channel:"email"},codes));
  $("update").replaceChildren(...list.map(([v,t])=>option(v,t)));
  if(list.some(([v])=>v===prior))$("update").value=prior;
 }
 function renderRules(){
  resetResults();$("rules").replaceChildren();
  for(const [i,r] of rules.entries()){
   const item=doc.createElement("li"),b=doc.createElement("button");b.type="button";b.className="secondary";b.textContent="Remove";b.disabled=busy||uncertain;
   const label=r.sport===null?"Organization-wide":catalog.find(x=>x[0]===r.sport)?.[1]||r.sport;
   item.append(label+" — "+(UPDATES.find(x=>x[0]===r.update)?.[1]||r.update)+" ",b);
   b.addEventListener("click",()=>{if(live()&&!busy&&!uncertain){rules.splice(i,1);renderRules();}});$("rules").append(item);
  }
 }
 function setBusy(v){busy=v;for(const n of ["verify","recheck"])if($(n))$(n).disabled=v;for(const n of buttonNames)$(n).disabled=v;for(const n of ["subject","body","sport","update"])$(n).disabled=v;for(const b of $("rules").querySelectorAll("button"))b.disabled=v||uncertain;updateReviewControls();}
 function clear(){clearInterval(timer);verifiedUntil=0;epoch++;busy=false;ops=null;$("history").replaceChildren();$("ops-result").textContent="Refresh campaign delivery status.";$("stop-confirm").checked=false;catalog=[];rules=[];id=null;revision=0;uncertain=false;saved=null;$("subject").value="";$("body").value="";$("sport").replaceChildren(option("","Organization-wide"));updateChoices();$("drafts").replaceChildren();renderRules();$("overview").replaceChildren();$("overview-status").textContent="Refresh live email status.";say("Sports load when you open Email Campaigns. Load or reconcile drafts to continue. Fresh administrator sign-in is required for private campaign operations.");setBusy(false);}
 async function run(work,privateAction=true){
  if(!live()||busy)return;
  if(privateAction&&windowSeconds&&Date.now()+1500>=verifiedUntil){
   say("Verify with your passkey before continuing. Your draft stays here.");
   $("verify").focus();return;
  }
  const ticket=epoch;setBusy(true);
  try{await work(()=>ticket===epoch&&live());}catch{if(ticket===epoch&&live())say("Unavailable. Check your session or sign in again; refresh operational status before retrying any delivery action.");}
  finally{if(ticket===epoch)setBusy(false);}
 }
 const metric=(term,val)=>{const dt=doc.createElement("dt"),dd=doc.createElement("dd");dt.textContent=term;dd.textContent=String(val);$("overview").append(dt,dd);};
 async function refresh(current){
  $("overview").replaceChildren();$("overview-status").textContent="Loading live status…";
  try{const v=parseOverview(await api.overview());if(!current())return;
   metric("Gmail connection",v.connected?"Connected":"Not connected");
   metric("Welcome / access delivery",v.deliveryEnabled&&v.schedulerHealthy?"Enabled · scheduler healthy":"Not ready");
   metric("Last automatic check",v.lastHeartbeat?new Date(v.lastHeartbeat).toLocaleString("en-US",{timeZone:"America/Chicago"})+" Central":"Not recorded");
   metric("Active email contacts",v.activeEmailContacts);
   metric("Messages accepted by Gmail (not inbox receipts)",v.accepted);
   metric("Pending messages",v.pending);metric("Expired pending messages",v.expiredPending);metric("Ambiguous sends requiring review",v.reviewRequired);
   metric("Daily reservations (UTC)",v.dailyReserved+" / "+v.dailyLimit);metric("Monthly reservations (UTC)",v.monthlyReserved+" / "+v.monthlyLimit);
   metric("Bulk email delivery",v.campaignEnabled?"Enabled by separate release":"Disabled");metric("SMS delivery",v.smsEnabled?"Enabled by separate release":"Disabled");
   $("overview-status").textContent=v.expiredPending||v.reviewRequired||!v.schedulerHealthy?"Delivery needs review. Do not resend ambiguous messages.":"Live email status refreshed.";
  }catch{if(current())$("overview-status").textContent="Live status unavailable; do not assume delivery is enabled.";}
 }
 async function loadCatalog(current){
  let v;
  try{v=publicSports?parsePublicSportCatalog(await publicSports()):await api.catalog();}
  catch{if(!current())return;try{v=await api.catalog();}catch{if(current()&&$("sports-status"))$("sports-status").textContent="Sports unavailable. Verify and reload before selecting a sport.";return;}}
  if(!current())return;
  const previous=field("sport");catalog=v;
  $("sport").replaceChildren(option("","Organization-wide"),...v.map(([k,t])=>option(k,t)));
  if(v.some(([k])=>k===previous))$("sport").value=previous;
  updateChoices();
  if($("sports-status"))$("sports-status").textContent=v.length+" active sports. Organization-wide shows only general, sponsorship and volunteer updates.";
 }
 function loadDraft(v,expected){
  if(v?.ok!==true||v.id!==expected||v.channel!=="email"||!Number.isSafeInteger(v.revision)||v.revision<1)throw Error("Invalid draft");
  const d=buildDraft(v,catalog.map(r=>r[0]));id=expected;revision=v.revision;rules=d.targets;$("subject").value=d.subject;$("body").value=d.body;uncertain=false;saved=fingerprint(d);renderRules();updateReviewControls();
 }
 async function loadList(current){
  if(uncertain&&id){const v=await api.read(id);if(!current())return;
   if(v?.ok===true)loadDraft(v,id);else if(v?.ok===false&&revision===0){uncertain=false;say("Previous draft absent. Save again with its original identity.");}else{say("Unable to reconcile previous save. No new save permitted.");return;}
  }
  const rows=await api.list();if(!current())return;$("drafts").replaceChildren();
  for(const r of rows){const b=doc.createElement("button");b.type="button";b.className="secondary";b.textContent=r.subject;
   b.addEventListener("click",()=>void run(async active=>{if(uncertain){say("Reconcile previous save first.");return;}const v=await api.read(r.id);if(active()){loadDraft(v,r.id);say("Private draft loaded. No message sent.");}}));$("drafts").append(b);}
  if(!uncertain)say(rows.length?"Private drafts loaded.":"No saved email drafts.");
 }
 $("refresh").addEventListener("click",()=>void run(openCampaign,false));
 $("catalog").addEventListener("click",()=>void run(loadCatalog,false));
 $("sport").addEventListener("change",updateChoices);
 $("add").addEventListener("click",()=>{if(!live()||busy||uncertain)return;const t={sport:field("sport")||null,update:field("update")};if(!validTarget({...t,channel:"email"},catalog.map(r=>r[0]))||rules.length>=30||rules.some(r=>fingerprint(r)===fingerprint(t)))return;rules.push(t);renderRules();});
 for(const n of ["subject","body"])$(n).addEventListener("input",resetResults);
 $("count").addEventListener("click",()=>void run(async current=>{if(!rules.length){say("Add an audience rule first.");return;}const v=await api.count(rules.map(r=>({...r})));if(current()){$("count-result").textContent=nonnegative(v?.count)?v.count+" unique eligible email contacts (current estimate; no send).":"Audience unavailable.";}}));
 $("list").addEventListener("click",()=>void run(async current=>{if(!catalog.length)await loadCatalog(current);if(current())await loadList(current);}));
 $("new").addEventListener("click",()=>{if(!live()||busy)return;if(uncertain){say("Reload the previous save first.");return;}id=null;revision=0;saved=null;rules=[];$("subject").value="";$("body").value="";renderRules();say("New private draft. Add audience rules.");});
 $("save").addEventListener("click",()=>void run(async current=>{
  if(uncertain){say("Reload the previous save before retrying.");return;}
  let d;try{d=snapshot();}catch(e){say(e.message);return;}
  const attempt=id||crypto.randomUUID(),rev=revision,fp=fingerprint(d);id=attempt;uncertain=true;
  let v;try{v=await api.save(attempt,rev,d);}catch{if(current())say("Save outcome uncertain. Reload drafts to reconcile the exact ID.");return;}
  if(!current())return;
  if(v?.ok!==true||v.id!==attempt||v.revision!==rev+1||v.channel!=="email"){say("Save could not be verified. Reload drafts before retrying.");return;}
  try{if(fingerprint(buildDraft(v,catalog.map(r=>r[0])))!==fp)throw Error("Mismatch");}catch{say("Saved content differs. Reload drafts before retrying.");return;}
  loadDraft(v,attempt);say("Private draft saved. No message sent.");
 }));
 $("preview").addEventListener("click",()=>{if(!live()||busy)return;try{const d=snapshot();$("preview-text").textContent="From: Heartland Athletics Group <no-reply@heartlandathleticsgroup.com>\nSubject: "+d.subject+"\n\n"+d.body+"\n\nCompete. Develop. Inspire.\n[Manage preferences] · [Unsubscribe]\n[Business mailing address]\n\nDraft preview only; links are placeholders.";say(saved===fingerprint(d)?"Saved draft preview. No send.":"Unsaved draft preview. No send.");}catch(e){say(e.message);}});
 $("approve-confirm").addEventListener("change",updateReviewControls);
 async function refreshSchedule(current){
  $("delivery-confirm").checked=false;plan=null;$("schedule-result").textContent="Loading schedule plan…";$("delivery-report").textContent="";
  if(!review?.reviewId){$("schedule-result").textContent="No current review.";return;}
  try{const v=await api.schedule("status",id,revision,review.reviewId);if(!current())return;plan=parseSchedule(v,review);planUncertain=false;renderPlan();}
  catch{if(current()){$("schedule-result").textContent="Plan unavailable. Refresh before making changes.";planUncertain=true;}}
 }
 function renderPlan(){
  if(!plan)return;
  $("schedule-result").textContent="Planning status: "+plan.planState+" · "+centralLabel(plan.plannedFor)+". "+(plan.deliveryAuthorized?"A separate delivery authorization exists; this planner cannot change it.":"No delivery authorization. Saving a date does not send or queue email.");
  const c=plan.counts;$("delivery-report").textContent="Queued: "+c.queued+" · Reserved: "+c.reserved+" · Started: "+c.started+" · Gmail accepted (not inbox delivery): "+c.accepted+" · Cancelled: "+c.cancelled+" · Held: "+c.held+" · Review required: "+c.reviewRequired+".";
 }
 function renderReview(){
  if(!review)return;
  $("review-result").textContent=review.reviewId?("Review: "+review.state+" · Frozen audience: "+review.frozenCount+" · Currently eligible: "+review.currentCount+" · Exact revision matches: "+review.matchingCount+". "+(review.audienceCurrent?"Audience matches.":"Audience changed or empty; review again before approval or planning.")+" No send authorization."):"Review: "+review.state+". No send authorization.";
 }
 async function reviewAction(action,current){
  if(!savedCurrent()||reviewUncertain&&action!=="status"||action==="approve"&&(!review?.canApprove||!$("approve-confirm").checked)||action==="revoke"&&!review?.reviewId)return;
  const prior=review?.reviewId||null;
  reviewUncertain=true;planUncertain=true;review=null;plan=null;$("approve-confirm").checked=false;$("schedule-date").value="";$("review-result").textContent="Checking exact draft and audience…";$("schedule-result").textContent="Refresh review before planning."; $("delivery-report").textContent="";
  try{const v=await api.review(action,id,revision,["approve","revoke"].includes(action)?prior:null);if(!current())return;review=parseReview(v,revision);reviewUncertain=false;renderReview();if(review.reviewId)await refreshSchedule(current);else{$("schedule-result").textContent="No current approved plan.";planUncertain=false;}}
  catch{if(current())$("review-result").textContent="Review result unavailable. Your administrator verification may have expired. Sign out and sign back in, reload the saved draft, and refresh review status before retrying.";}
 }
 for(const [button,action] of [["review-status","status"],["review","review"],["approve","approve"],["revoke","revoke"]])$(button).addEventListener("click",()=>void run(current=>reviewAction(action,current)));
 $("schedule-status").addEventListener("click",()=>void run(refreshSchedule));
 async function scheduleAction(action,current){
  if(!savedCurrent()||!review?.reviewId||!plan||planUncertain||reviewUncertain||plan.deliveryAuthorized)return;
  let date=null;
  if(action==="plan"){if(review.state!=="approved"||!review.audienceCurrent||!plan.audienceCurrent)return;try{date=centralScheduleISO(field("schedule-date"));}catch(e){$("schedule-result").textContent=e.message;return;}}
  else if(!["planned","past-due","stale"].includes(plan.planState))return;
  const version=plan.planVersion;$("delivery-confirm").checked=false;planUncertain=true;$("schedule-result").textContent="Saving planning metadata only…";
  try{const v=await api.schedule(action,id,revision,review.reviewId,version,date);if(!current())return;plan=parseSchedule(v,review);if(plan.planVersion!==version+1)throw Error("Plan revision mismatch");planUncertain=false;$("schedule-date").value="";renderPlan();}
  catch{if(current())$("schedule-result").textContent="Save outcome not confirmed. Refresh schedule status before retrying.";}
 }
 $("schedule-save").addEventListener("click",()=>void run(current=>scheduleAction("plan",current)));
 $("schedule-cancel").addEventListener("click",()=>void run(current=>scheduleAction("cancel",current)));

 function updateOpsControls(){
  const existing=ops?.history.some(r=>r.reviewId===review?.reviewId);
  if(existing){$("schedule-date").disabled=true;$("schedule-save").disabled=true;$("schedule-cancel").disabled=true;}
  const ready=(!windowSeconds||Date.now()<verifiedUntil)&&!busy&&savedCurrent()&&!reviewUncertain&&!planUncertain&&review?.state==="approved"&&review.audienceCurrent===true&&plan?.audienceCurrent===true&&ops?.readiness.ready===true&&!existing;
  if($("next"))$("next").textContent=windowSeconds&&Date.now()>=verifiedUntil?"Verify again to authorize delivery. Your draft stays here.":existing?"Already authorized. Check campaign history before creating another.":!savedCurrent()?"Save the current draft first.":review?.state!=="approved"?"Review the audience and approve this draft first.":!plan?.audienceCurrent||!review.audienceCurrent?"Refresh review and schedule status. Check the audience before approving.":!ops?.readiness.ready?"Refresh campaign readiness and history.":"Check the authorization box to enable Send Now.";
  $("delivery-confirm").disabled=!ready;$("send-now").disabled=!ready||!$("delivery-confirm").checked;
  $("schedule-delivery").disabled=!ready||!$("delivery-confirm").checked||plan?.planState!=="planned";
  $("ops-refresh").disabled=busy;$("stop-confirm").disabled=busy;$("stop").disabled=busy||!$("stop-confirm").checked;
  for(const b of $("history").querySelectorAll("button"))b.disabled=busy||!ops;
 }
 function renderOps(){
  if(!ops)return;
  const g=ops.readiness;
  $("ops-result").textContent=g.ready?"Campaign release ready. Daily cap "+g.dailyLimit+"; monthly cap "+g.monthlyLimit+". Capacity and consent are rechecked at delivery.":"Bulk email locked. Drafts and internal planning remain available; Send Now and Schedule Delivery are disabled.";
  $("history").replaceChildren();
  if(!ops.history.length){const p=doc.createElement("p");p.textContent="No authorized campaign history."; $("history").append(p);}
  for(const r of ops.history){
   const item=doc.createElement("div");item.className="record-card";
   const h=doc.createElement("strong");h.textContent=r.subject;
   const p=doc.createElement("p");p.textContent="Revision "+r.revision+" · "+centralLabel(r.plannedFor)+" · "+r.state+(r.armed?" · waiting for scheduler":"")+(r.authorized?" · delivery authorized":"");
   const c=doc.createElement("p");c.textContent="Queued "+r.counts.queued+" · Reserved "+r.counts.reserved+" · Started "+r.counts.started+" · Gmail accepted "+r.counts.accepted+" (not inbox delivery) · Cancelled "+r.counts.cancelled+" · Held "+r.counts.held+" · Review required "+r.counts.reviewRequired;
   item.append(h,p,c);
   if(r.state!=="cancelled"&&(r.armed||r.authorized||r.counts.queued||r.counts.reserved)){
    const b=doc.createElement("button");b.type="button";b.className="secondary";b.textContent="Cancel remaining delivery";
    b.addEventListener("click",()=>{if(!live()||busy||!ops||!globalThis.confirm("Cancel remaining delivery for this exact campaign? Messages already started may still arrive."))return;void run(current=>operate("cancel",{reviewId:r.reviewId,revision:r.revision,confirm:true},current));});
    item.append(b);
   }$("history").append(item);
  }
  updateOpsControls();
 }
 async function operate(action,args,current){
  ops=null;$("delivery-confirm").checked=false;$("stop-confirm").checked=false;$("history").replaceChildren();$("ops-result").textContent="Checking campaign operation…";updateReviewControls();
  try{
   const v=await api.operations(action,args);if(!current())return;
   if(v?.ok!==true){$("ops-result").textContent=v?.reason==="release-locked"?"Campaign release is locked. No delivery authorized. Refresh status.":"Campaign operation refused. Refresh status and review the exact draft before retrying.";return;}
   ops=parseOperations(v,action);renderOps();
   if(action==="send-now"||action==="schedule"){$("ops-result").textContent="Delivery authorized for the exact campaign. Awaiting native scheduler; not a delivery receipt.";if(review?.reviewId)await refreshSchedule(current);}
   else if(action==="stop")$("ops-result").textContent="Campaign sending stopped. Waiting and not-yet-started email jobs cancelled. Already-started messages may still arrive. Welcome email and SMS are unaffected.";
   else if(action==="cancel")$("ops-result").textContent="Remaining campaign delivery cancelled. Already-started messages may still arrive.";
  }catch{if(current())$("ops-result").textContent="Outcome unverified. Refresh campaign history before retrying. Do not resend ambiguous messages.";}
 }
 $("delivery-confirm").addEventListener("change",updateOpsControls);
 $("stop-confirm").addEventListener("change",updateOpsControls);
 $("ops-refresh").addEventListener("click",()=>void run(current=>operate("status",{},current)));
 $("stop").addEventListener("click",()=>{if(!live()||busy||!$("stop-confirm").checked)return;void run(current=>operate("stop",{confirm:true},current));});
 for(const [button,action] of [["send-now","send-now"],["schedule-delivery","schedule"]])$(button).addEventListener("click",()=>{
  if(!live()||busy||$(button).disabled||!savedCurrent()||!review?.reviewId||!plan||!$("delivery-confirm").checked)return;
  const args={reviewId:review.reviewId,revision,planVersion:plan.planVersion,expectedCount:review.frozenCount,confirm:true};
  void run(current=>operate(action,args,current));
 });

 function tick(){
  if(!live()){clearInterval(timer);return;}
  const left=Math.max(0,Math.ceil((verifiedUntil-Date.now())/1000));
  $("window").textContent=left?"Verified for "+Math.floor(left/60)+":"+String(left%60).padStart(2,"0")+" more. You can refresh without losing your draft.":"Verification expired. Verify with your passkey, or sign in again with password and authenticator. Keep this page open to preserve unsaved work.";
  if(!left){clearInterval(timer);$("delivery-confirm").checked=false;$("approve-confirm").checked=false;updateReviewControls();}
 }
 async function check(current){
  if(!windowSeconds)return true;
  const start=Date.now();let seconds=0;
  try{seconds=await windowSeconds();}catch{}
  if(!current())return false;
  clearInterval(timer);verifiedUntil=Number.isInteger(seconds)&&seconds>0&&seconds<=300?start+seconds*1000:0;
  timer=setInterval(tick,1000);tick();return verifiedUntil>Date.now();
 }
 async function openCampaign(current){
  await loadCatalog(current);if(!current())return;
  if(!await check(current)){if(current())say("Verify above to count contacts, save, review or send.");return;}
  await refresh(current);if(current())await operate("status",{},current);
  if(current()&&savedCurrent())await reviewAction("status",current);
  if(current()&&!uncertain)say("Campaign verification refreshed. Review your selections before sending.");
 }
 for(const n of ["verify","recheck"])$(n)?.addEventListener("click",()=>void run(async current=>{
  $("delivery-confirm").checked=false;$("approve-confirm").checked=false;ops=null;
  try{await reverify();}catch{if(current()){clearInterval(timer);verifiedUntil=0;tick();$("next").textContent=$("window").textContent="Verification did not finish. Use your approved passkey or sign in again. No message sent.";}return;}
  if(current())await openCampaign(current);
 },false));
 root.querySelectorAll("[data-module]").forEach(b=>b.addEventListener("click",()=>{
  if(b.dataset.module!=="email"){clear();return;}
  const ticket=epoch;queueMicrotask(()=>{if(ticket===epoch&&live())void run(openCampaign,false);});
 }));
 clear();return {clear};
}
