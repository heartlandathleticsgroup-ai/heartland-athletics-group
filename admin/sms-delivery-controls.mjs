import {centralLabel,centralScheduleISO} from "./email-review-planning.mjs?v=1";
const uuid=v=>typeof v==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(v);
const requireOK=ok=>{if(!ok)throw Error("Delivery unavailable");};
const label={scheduled:"Scheduled",queued:"Queued",cancelled:"Cancelled",expired:"Expired",held:"Held for review",complete:"Processing finished"};
export function mountDeliveryControls($,{delivery,context,live}){
 let offer=null,order=null,epoch=0,busy=false,timer;
 const pending=new Map();
 const warning="Outcome unknown. Check delivery status before any further action.";
 const info=t=>{$("deliveryInfo").textContent=t;};
 const active=()=>typeof delivery==="function"&&live();
 const approved=c=>c.fresh&&c.review?.state==="approved"&&c.review.audienceCurrent;
 const same=(a,b)=>a.id===b.id&&a.revision===b.revision&&a.review?.reviewId===b.review?.reviewId&&a.time===b.time&&a.fresh===b.fresh;
 function controls(){
  const c=context(),reconcile=pending.has(c.id),locked=busy||c.busy||!active();
  const valid=offer&&Date.now()<offer.expires&&same(c,offer.context)&&approved(c)&&!reconcile;
  $("checkDelivery").disabled=locked||!approved(c)||reconcile||!!order;
  $("checkStatus").disabled=locked||!c.id;
  $("confirmLabel").hidden=!valid;
  for(const name of ["sendNow","schedule"])$(name).disabled=locked||!valid||offer.kind!==name||$("confirm").value!==offer.phrase;
  $("cancelDelivery").disabled=locked||!order||reconcile;
 }
 function reset(){
  clearTimeout(timer);offer=null;order=null;$("confirm").value="";
 }
 function clear(){
  epoch++;busy=false;reset();$("fields").disabled=context().busy;
  info(pending.has(context().id)?warning:delivery?"Approve a saved draft to review delivery. Check status before resubmitting an uncertain request.":"Delivery is locked. Approving a draft does not send it.");
  controls();
 }
 async function run(action){
  controls();
  if(!active()||busy||$(action).disabled)return;
  const c=context(),seq=++epoch,prior=offer,previous=order,unresolved=pending.get(c.id);
  busy=true;reset();controls();$("fields").disabled=true;
  const args={p_action:action,p_draft:c.id,p_review:null,p_revision:c.revision,p_at:null,p_key:null,p_count:null};
  try{
   if(action==="checkDelivery"){
    args.p_review=c.review.reviewId;
    args.p_at=c.time?centralScheduleISO(c.time):null;
   }else if(action==="checkStatus"){
    if(unresolved){args.p_key=unresolved.key;args.p_review=unresolved.reviewId;}
   }else if(action==="cancelDelivery"){
    args.p_key=previous.key;args.p_review=previous.reviewId;
   }else if(action!=="checkStatus"){
    args.p_key=prior.key;args.p_review=c.review.reviewId;args.p_count=prior.count;
    args.p_at=prior.at;
   }
   if(action!=="checkStatus"&&action!=="checkDelivery"){
    pending.set(c.id,{key:args.p_key,reviewId:args.p_review,count:args.p_count??previous.count,action});
   }
   const r=await delivery(args);
   if(seq!==epoch||!active()||!same(c,context()))return;
   requireOK(r?.ok===true&&r.draft===c.id&&r.action===action);
   if(action==="checkDelivery"){
    const expires=Date.parse(r.expires),at=Date.parse(r.due),now=Date.now();
    requireOK(r.state==="quoted"&&r.reviewId===args.p_review&&r.revision===c.revision&&uuid(r.key)&&
     Number.isSafeInteger(r.count)&&r.count>0&&r.count<=c.review.frozenCount&&r.count<=10&&
     Number.isSafeInteger(r.reserveMicros)&&r.reserveMicros>=r.count*500000&&r.reserveMicros<=5000000&&
     expires>now&&expires<=now+65000&&(args.p_at?at===Date.parse(args.p_at):Math.abs(at-now)<60000));
    const phrase=(c.time?"SCHEDULE ":"SEND ")+r.count;
    offer={expires,context:c,key:r.key,count:r.count,at:args.p_at,kind:c.time?"schedule":"sendNow",phrase};
    info(r.count+" of "+c.review.frozenCount+" recipients qualify for "+(c.time?centralLabel(r.due):"immediate queuing")+
     ". Reserve up to $"+(Math.ceil(r.reserveMicros/10000)/100).toFixed(2)+". Type "+phrase+" to confirm.");
    timer=setTimeout(()=>{if(seq===epoch){reset();info("Delivery review expired. Review again.");controls();}},expires-now);
   }else if(r.state==="none"&&action==="checkStatus"){
    requireOK(!unresolved);info("No delivery order found for this draft.");
   }else if(action==="checkStatus"&&r.state==="unused"){
    requireOK(unresolved&&unresolved.action!=="cancelDelivery"&&r.key===unresolved.key&&r.reviewId===unresolved.reviewId&&r.count===unresolved.count);
    pending.delete(c.id);info("The original quote expired unused. Review delivery again.");
   }else{
    requireOK(Object.hasOwn(label,r.state)&&uuid(r.key)&&uuid(r.reviewId)&&Number.isSafeInteger(r.count)&&r.count>=1&&r.count<=33);
    if(action!=="checkStatus")requireOK(r.key===args.p_key&&r.reviewId===args.p_review&&
     (action==="cancelDelivery"?r.state==="cancelled":r.count===args.p_count&&r.state===(action==="schedule"?"scheduled":"queued")));
    if(unresolved)requireOK(r.key===unresolved.key&&r.reviewId===unresolved.reviewId&&r.count===unresolved.count);
    pending.delete(c.id);
    if(["scheduled","queued"].includes(r.state))order=r;
    info(label[r.state]+" for "+r.count+" recipients. Check receipts for actual delivery. Cancellation cannot recall an in-flight message.");
   }
  }catch{
   if(seq===epoch)info(pending.has(c.id)?warning:"Delivery unavailable. Check the time, authorization, policy and budget.");
  }finally{
   if(seq===epoch){busy=false;$("fields").disabled=context().busy;if(!active())clear();else controls();}
  }
 }
 for(const k of ["checkDelivery","checkStatus","cancelDelivery","sendNow","schedule"])$(k).addEventListener("click",()=>void run(k));
 $("confirm").addEventListener("input",controls);
 return {clear,controls,forget(){pending.clear();clear();}};
}
