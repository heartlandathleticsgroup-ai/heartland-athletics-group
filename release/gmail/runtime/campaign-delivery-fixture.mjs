import {communicationsMode} from "./communications-mode.mjs";
// Isolated campaign dispatch acceptance contract, not a production sender.
// No provider transport, credentials, scheduler, database connection or HTTP route.
// Future durable ledger must implement atomic claim/start/finish and current consent.
import {smsPreview,smsSegments,emailPreview} from "../../../admin/campaign-preview.mjs";
export const CAMPAIGN_RUNTIME_UNLOCKED=false;
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const integer=(v,min,max)=>Number.isSafeInteger(v)&&v>=min&&v<=max;
function plan(j){
 if(!j||!uuid(j.ticket)||!uuid(j.reviewId)||!uuid(j.methodId)||!integer(j.revision,1,Number.MAX_SAFE_INTEGER))throw Error("Invalid reserved campaign");
 if(j.channel==="sms"){
  if(!/^\+1[2-9][0-9]{9}$/.test(j.destination||""))throw Error("Invalid destination");
  const body=smsPreview(j.body),{segments}=smsSegments(body);
  // Candidate cap, not approved production policy. Avoid provider truncation.
  if(new TextEncoder().encode(body).length>650||segments>10)throw Error("SMS exceeds fixture limit");
  return Object.freeze({channel:"sms",destination:j.destination,body,units:segments});
 }
 if(j.channel==="email"){
  if(typeof j.destination!=="string"||j.destination.length>254||!/^\S+@[^\s@]+\.[^\s@]+$/.test(j.destination)||/[\x00-\x20\x7f,;<>]/.test(j.destination))throw Error("Invalid destination");
  const preview=emailPreview(j.subject,j.body);
  // Fixture deliberately uses preview placeholders and cannot send a real email.
  return Object.freeze({channel:"email",destination:j.destination,subject:preview.subject,body:preview.body,units:1,previewOnly:true});
 }
 throw Error("Invalid channel");
}
export function disabledCampaignRuntime(){return async()=>"disabled";}
export function createCampaignDeliveryFixture({mode,ready,claim,start,finish,deliverFixture}){
 if(!communicationsMode(mode)||[ready,claim,start,finish,deliverFixture].some(x=>typeof x!=="function")||deliverFixture===globalThis.fetch)throw Error("Campaign delivery disabled");
 let busy=false;
 return async()=>{
  if(busy)return "busy";
  busy=true;
  try{
   // Independent global, channel and campaign gates; provider approval must be
   // included in durable ready/start checks. No caller-supplied recipient or content.
   if(await ready()!==true)return "disabled";
   const j=await claim();if(j===null)return "empty";
   if(!uuid(j?.ticket))return "held";
   let outcome="held",receipt=null;
   try{
    const message=plan(j);
    // Atomic start must bind exact review/revision/recipient and rendered content,
    // recheck consent, quiet hours/provider approval and reserve approved budget.
    // Only one start can succeed for a reserved ticket across worker instances.
    if(await start(Object.freeze({ticket:j.ticket,reviewId:j.reviewId,revision:j.revision,methodId:j.methodId,message}))!==true)outcome="cancelled";
    else{
     const result=await deliverFixture(message);
     if(result?.accepted===true&&typeof result.receipt==="string"&&/^[A-Za-z0-9_-]{1,128}$/.test(result.receipt)){outcome="accepted";receipt=result.receipt;}
     else if(message.channel==="sms"&&result?.providerBlocked===true)outcome="provider-blocked";
     // Any ambiguous result held, never automatically retry.
    }
   }catch{outcome="held";}
   try{if(await finish(j.ticket,outcome,receipt)!==true)return "held";}catch{return "held";}
   return outcome;
  }catch{return "held";}finally{busy=false;}
 };
}
