import {Buffer} from "node:buffer";
import {fixedNotification} from "./contract.mjs";
import {createGmailCampaignBrokerFixture} from "../gmail/runtime/gmail-campaign-broker-candidate.mjs";
import {INQUIRY_HOSTED_RUNTIME_ENABLED} from "./release-flags.mjs";
import {boundedJson} from "./transport-candidate.mjs";
const SCOPE="https://www.googleapis.com/auth/gmail.send",SEND="https://gmail.googleapis.com/gmail/v1/users/me/messages/send";
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(x);
export function notificationMime(id){
 const m=fixedNotification(id);
 return Buffer.from(["From: Heartland Athletics Group <"+m.from+">","To: "+m.to,"Subject: "+m.subject,"MIME-Version: 1.0","Content-Type: text/plain; charset=UTF-8","Content-Transfer-Encoding: 7bit","",""+m.text.replace(/\n/g,"\r\n")].join("\r\n")).toString("base64url");
}
// Private wake admission remains a mandatory independent deployment prerequisite.
// The fixture uses the same existing send-only OAuth broker algorithm, not its campaign RPC.
export function createInquiryNotificationWorker({mode,execute,brokerExecute,vaultFor,request,clientId,clientSecret}={}){
 if((mode!=="isolated"&&!(mode==="hosted-review"&&INQUIRY_HOSTED_RUNTIME_ENABLED))||[execute,brokerExecute,vaultFor,request].some(x=>typeof x!=="function")||request===globalThis.fetch)return async()=>({state:"locked"});
 const broker=createGmailCampaignBrokerFixture({mode:mode==="isolated"?"isolated-acceptance":"release-candidate",credentialSource:r=>brokerExecute("broker",[r.ticket,r.generation]),vaultFor,fetchFixture:request,clientId,clientSecret});
 let busy=false;
 return async()=>{
  if(busy)return {state:"busy"};busy=true;let job=null,accepted=false;
  try{
   job=await execute("claim",[]);
   if(!job)return {state:"idle"};
   if(!uuid(job.ticket)||!uuid(job.inquiryId)||!Number.isSafeInteger(job.generation)||job.generation<0)throw Error("Invalid claim");
   const token=await broker({ticket:job.ticket,generation:job.generation});
   if(!token||token.scope!==SCOPE||token.generation!==job.generation)return {state:"held"};
   if(await execute("authorize",[job.ticket,job.generation])!==true)return {state:"held"};
   const r=await boundedJson(request,SEND,{method:"POST",headers:{Authorization:"Bearer "+token.accessToken,"Content-Type":"application/json"},body:JSON.stringify({raw:notificationMime(job.inquiryId)})});
   accepted=typeof r?.id==="string"&&/^[A-Za-z0-9_-]{1,128}$/.test(r.id);
   if(accepted&&await execute("finish",[job.ticket,r.id])===true)return {state:"accepted"};
   return {state:"held"};
  }catch{return {state:"held"};}finally{busy=false;}
 };
}
