// All authorized actions below are drafts, frozen reviews or aggregate reads.
// No RPC for dispatch, provider operations, scheduling, quotas or permission changes.
import {mountDeliveryControls} from "./sms-delivery-controls.mjs";
import {UPDATES,validTarget,parsePublicSportCatalog} from "../subscribe/sport-contract.mjs";
import {centralScheduleISO,centralLabel,parseReview} from "./email-review-planning.mjs?v=1";
import {budget,readSnapshot,renderAlert,targetsFor} from "./sms-campaign-model.mjs?v=1";
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(v);
const validRevision=n=>Number.isSafeInteger(n)&&n>0;
const validTitle=s=>typeof s==="string"&&s.trim().length>0&&s.length<=150&&!/[\u0000-\u001f\u007f]/.test(s);
const dollars=n=>new Intl.NumberFormat("en-US",{style:"currency",currency:"USD",maximumFractionDigits:3}).format(n/1e6);
const invalid=()=>{throw Error("Refresh the saved draft and try again.");};
export function mountSmsPlanning(host,{allowed,rpc,delivery=null}){
 const d=host.ownerDocument,root=host.querySelector("[data-sms-planning]");
 if(!root||typeof rpc!=="function"||typeof allowed!=="function")throw Error("Missing campaign host");
 const el=(tag,text)=>{const n=d.createElement(tag);if(text!==undefined)n.textContent=text;return n;};
 const opt=(v,t)=>{const n=el("option",t);n.value=v;return n;};
 const $=name=>root.querySelector("[data-field='"+name+"']");
 const status=t=>{$("status").textContent=t;};
 const live=()=>allowed()&&host.isConnected&&!host.hidden;
 let gen=0,busy=false,uncertain=false,catalog=[],rules=[],id=null,revision=0,saved=null,review=null,expires;
 const list=$("draft"),title=$("title"),body=$("body"),time=$("time");
 const codes=()=>catalog.map(c=>c[0]);
 const current=()=>JSON.stringify([title.value,body.value,rules]);
 const fresh=()=>!!id&&saved===current()&&!uncertain;
 const call=async(n,name,args)=>{
  if(!live()||gen!==n)throw Error("Access unavailable");
  const v=await rpc(name,args);
  if(gen!==n||!live())throw Error("Session changed");
  return v;
 };
 const dispatch=mountDeliveryControls($,{delivery,live,context:()=>({id,revision,review,fresh:fresh(),time:time.value,busy})});
 function wipeReport(){
  clearTimeout(expires);
  for(const k of ["counts","history","cost"])$(k).replaceChildren();
  $("result").hidden=true;
 }
 function controls(){
  dispatch.controls();
  $("fields").disabled=busy;
  $("load").disabled=!uuid(list.value);
  $("save").disabled=uncertain||!catalog.length;
  $("inspect").disabled=!catalog.length;
  $("review").disabled=!fresh();
  $("approve").disabled=!fresh()||!review?.canApprove;
  $("revoke").disabled=!fresh()||!review?.reviewId;
 }
 function paint(){
  $("targets").replaceChildren();
  rules.forEach(({sport,update},index)=>{
   const label=el("label"),box=el("input");box.type="checkbox";box.checked=rules[index].selected;
   label.append(box,el("span",(sport?catalog.find(([c])=>sport===c)?.[1]+" · ":"")+UPDATES.find(([c])=>c===update)[1]));
   box.addEventListener("change",()=>{rules[index].selected=box.checked;invalidate();});
   $("targets").append(label);
  });
 }
 function choose(items=[]){
  rules=UPDATES.flatMap(([update])=>[null,...codes()].filter(sport=>validTarget({sport,update,channel:"sms"},codes()))
   .map(sport=>({sport,update,selected:items.some(t=>t.sport===sport&&t.update===update)})));
  paint();
 }
 function preview(){
  $("preview").textContent="";$("length").textContent="";
  if(!body.value)return;
  try{
   const v=renderAlert(body.value);
   $("preview").textContent=v.message;
   $("length").textContent=v.encoding+" · "+v.segments+" segment"+(v.segments===1?"":"s")+" per recipient · "+v.bytes+"/650 bytes";
  }catch(err){$("length").textContent=err.message;}
 }
 function invalidate(){
  dispatch.clear();wipeReport();review=null;$("reviewState").textContent="";
  preview();controls();status(uncertain?"Refresh and reopen a saved draft before editing.":"");
 }
 function reset(){
  id=null;revision=0;saved=null;review=null;uncertain=false;list.value="";
  title.value=body.value=time.value="";choose();invalidate();
 }
 function clear(){
  gen++;busy=false;dispatch.forget();catalog=[];list.replaceChildren(opt("","Choose a saved SMS draft"));reset();
  $("targets").replaceChildren();rules=[];status("");
 }
 function draft(){
  if(!validTitle(title.value))throw Error("Give your draft a short internal title.");
  const message=renderAlert(body.value);
  return {subject:title.value.trim(),body:message.body,targets:targetsFor(rules.filter(r=>r.selected),codes())};
 }
 function install(v,expected){
  if(v?.ok!==true||!uuid(v.id)||v.id!==expected||!validRevision(v.revision)||v.channel!=="sms"||!validTitle(v.subject))invalid();
  const targets=targetsFor(v.targets,codes());renderAlert(v.body);
  title.value=v.subject;body.value=v.body;time.value="";id=v.id;revision=v.revision;
  choose(targets);saved=current();uncertain=false;invalidate();
  if(!Array.from(list.options).some(o=>o.value===id))list.append(opt(id,title.value));
  list.value=id;list.selectedOptions[0].textContent=title.value;
 }
 function heading(text){$("reviewState").textContent=text;}
 function report(s,v){
  const cost=budget(s,v.segments);
  $("counts").textContent=s.matched+" matched your topics · "+s.confirmed+" have a delivered confirmation · "+s.inWindow+" meet local time and policy checks at "+centralLabel(s.at)+".";
  $("cost").textContent=cost.segments+" projected segments ("+dollars(cost.projectedMicros)+" estimate). H.A.G. reserves "+cost.reservedUnits+" units ("+dollars(cost.reservedMicros)+" at the planning rate). Capacity under the budget is "+cost.plannedCapacity+" recipients. The configured limits allow at most "+cost.configuredCapacity+" recipients before any other delivery checks. "+(s.inWindow>cost.configuredCapacity?"This audience exceeds the limits.":"");
  const h=$("history");h.replaceChildren();
  if(!s.history.length)h.append(el("p","No SMS campaign deliveries recorded."));
  for(const x of s.history)h.append(el("p",centralLabel(x.at)+" · "+x.total+" total · "+x.delivered+" delivered · "+x.awaiting+" awaiting a receipt · "+x.attention+" need review"));
  $("result").hidden=false;expires=setTimeout(wipeReport,60000);
 }
 for(const node of [body,title])node.addEventListener("input",invalidate);
 time.addEventListener("input",()=>{dispatch.clear();wipeReport();status("");});
 list.addEventListener("change",controls);
 async function act(kind){
  if(busy||!live())return;
  dispatch.clear();const n=++gen;busy=true;controls();wipeReport();status("Checking…");
  let mutation=false;
  try{
   if(kind==="refresh"){
    const raw=await call(n,"hag_sport_admin",{p_action:"catalog"});
    if(!Array.isArray(raw)||raw.length>40||raw.some(x=>typeof x?.active!=="boolean"))invalid();
    const incoming=parsePublicSportCatalog(raw.filter(x=>x.active));
    const rows=await call(n,"hag_sport_admin_drafts",{p_action:"list"});
    if(!Array.isArray(rows)||rows.length>50)invalid();
    const drafts=rows.filter(r=>r?.channel==="sms");
    if(drafts.some(r=>!uuid(r.id)||!validTitle(r.subject)||!validRevision(r.revision)))invalid();
    list.replaceChildren(opt("","Choose a saved SMS draft"),...drafts.map(r=>opt(r.id,r.subject)));
    if(JSON.stringify(catalog)!==JSON.stringify(incoming)){
     const selected=rules.filter(r=>r.selected);catalog=incoming;choose(selected);review=null;saved=null;heading("");
    }
    status("Interests and saved drafts refreshed.");return;
   }
   if(kind==="new"){reset();return;}
   if(kind==="load"){
    const which=list.value;if(!uuid(which))invalid();
    const v=await call(n,"hag_sport_admin_drafts",{p_action:"read",p_id:which});
    install(v,which);status("Draft loaded.");return;
   }
   if(kind==="inspect"){
    let v,targets,at;
    try{
     v=renderAlert(body.value);targets=targetsFor(rules.filter(r=>r.selected),codes());
     at=time.value?centralScheduleISO(time.value):null;
    }catch(error){status(error.message);return;}
    const res=await call(n,"hag_sms_campaign_inspection",{p_targets:targets,p_at:at});
    report(readSnapshot(res,at),v);status("Snapshot only. Nothing was scheduled or sent.");return;
   }
   if(kind==="save"){
    if(uncertain)invalid();
    let x;
    try{x=draft();}catch(error){status(error.message);return;}
    const which=id??crypto.randomUUID(),rev=revision;
    mutation=true;
    const v=await call(n,"hag_sport_admin_drafts",{p_action:"save",p_id:which,p_revision:rev,p_channel:"sms",p_subject:x.subject,p_body:x.body,p_targets:x.targets});
    if(v?.revision!==rev+1||v.subject!==x.subject||v.body!==x.body||!Array.isArray(v.targets)||
      JSON.stringify(v.targets.map(t=>[t.sport,t.update]))!==JSON.stringify(x.targets.map(t=>[t.sport,t.update])))invalid();
    install(v,which);status("Draft saved. Review the audience before approving delivery.");return;
   }
   if(!fresh()||!["review","approve","revoke"].includes(kind)||
      kind==="approve"&&!review?.canApprove||kind==="revoke"&&!review?.reviewId)invalid();
   const previous=kind==="review"?null:review.reviewId;
   mutation=true;review=null;heading("");
   const v=await call(n,"hag_sport_admin_campaign_review",{p_action:kind,p_draft:id,p_revision:revision,p_review:previous});
   const result=parseReview(v,revision);
   if(result.state!==({review:"reviewed",approve:"approved",revoke:"revoked"})[kind]||
     kind==="approve"&&(result.reviewId!==previous||!result.audienceCurrent))invalid();
   review=result;heading("Draft "+result.state+(result.reviewId?" · "+result.matchingCount+" matching preferences":"")+".");
   status("Internal review only. No delivery was authorized.");
  }catch(e){
   if(n!==gen||!live())return;
   review=null;heading("");wipeReport();
   if(mutation)uncertain=true;
   status(mutation?"Change unconfirmed. Refresh and reopen the draft before continuing.":(kind==="inspect"?"Cannot calculate the audience. Check your message, selections, time and administrator access.":"Check the draft or refresh administrator access."));
  }finally{if(n===gen){busy=false;if(!live())clear();else controls();}}
 }
 for(const k of ["new","load","refresh","save","inspect","review","approve","revoke"])$(k).addEventListener("click",()=>void act(k));
 const watch=new MutationObserver(()=>{if(host.hidden)clear();});
 watch.observe(host,{attributes:true,attributeFilter:["hidden"]});
 clear();return {clear};
}
