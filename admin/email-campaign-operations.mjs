// Strict, aggregate-only campaign operational response.
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(x);
const integer=x=>Number.isSafeInteger(x)&&x>=0;
const stamp=x=>typeof x==="string"&&Number.isFinite(Date.parse(x));
const keys=["queued","reserved","started","accepted","cancelled","held","reviewRequired"];
export function parseOperations(v,action){
 if(v?.ok!==true||v.version!==1||v.action!==action||!v.readiness||!Array.isArray(v.history)||v.history.length>50)throw Error("Campaign operation unavailable");
 const g=v.readiness;
 if(["ready","releaseEnabled","channelEnabled"].some(k=>typeof g[k]!=="boolean")||!integer(g.dailyLimit)||!integer(g.monthlyLimit)||g.expiresAt!==null&&!stamp(g.expiresAt)||g.ready&&(!g.releaseEnabled||!g.channelEnabled||g.dailyLimit<1||g.monthlyLimit<1||g.expiresAt===null))throw Error("Invalid readiness");
 const history=v.history.map(r=>{
  if(!uuid(r?.reviewId)||!integer(r.revision)||r.revision<1||!integer(r.planVersion)||r.planVersion<1||typeof r.subject!=="string"||!r.subject.length||r.subject.length>150||!stamp(r.plannedFor)||!stamp(r.expiresAt)||!["waiting","staged","held","cancelled"].includes(r.state)||typeof r.armed!=="boolean"||typeof r.authorized!=="boolean"||!integer(r.maxUnits)||r.maxUnits<1||r.maxUnits>10000||!r.counts||keys.some(k=>!integer(r.counts[k])))throw Error("Invalid history");
  return {reviewId:r.reviewId,revision:r.revision,planVersion:r.planVersion,subject:r.subject,plannedFor:r.plannedFor,expiresAt:r.expiresAt,state:r.state,armed:r.armed,authorized:r.authorized,maxUnits:r.maxUnits,counts:Object.fromEntries(keys.map(k=>[k,r.counts[k]]))};
 });
 if(new Set(history.map(r=>r.reviewId)).size!==history.length)throw Error("Duplicate history");
 return {readiness:{ready:g.ready,releaseEnabled:g.releaseEnabled,channelEnabled:g.channelEnabled,dailyLimit:g.dailyLimit,monthlyLimit:g.monthlyLimit,expiresAt:g.expiresAt},history};
}
export function operationArgs(action,{reviewId=null,revision=null,planVersion=null,expectedCount=null,confirm=false}={}){
 if(!["status","send-now","schedule","cancel","stop"].includes(action)||typeof confirm!=="boolean"||action!=="status"&&!confirm)throw Error("Explicit confirmation required");
 if(["status","stop"].includes(action)){if([reviewId,revision,planVersion,expectedCount].some(x=>x!==null))throw Error("Global action only");}
 else{
  if(!uuid(reviewId)||!integer(revision)||revision<1)throw Error("Exact review required");
  if(action==="cancel"){if(planVersion!==null||expectedCount!==null)throw Error("Invalid cancellation");}
  else if(!integer(planVersion)||!integer(expectedCount)||expectedCount<1||expectedCount>10000)throw Error("Exact plan and audience required");
 }
 return {p_action:action,p_review:reviewId,p_revision:revision,p_plan_version:planVersion,p_expected_count:expectedCount,p_confirm:confirm};
}
