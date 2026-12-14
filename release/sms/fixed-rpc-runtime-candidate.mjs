import {createFixedMachineRpc} from "./fixed-rpc-client-candidate.mjs";
import {createAuthenticatedWebhook} from "./webhook-candidate.mjs";
import {loadTwilioProfile,REGISTERED_CONFIRMATION} from "./twilio-profile-candidate.mjs";
import {createOperationalProvider} from "./operational-provider-candidate.mjs";
export const FIXED_SMS_RUNTIME_UNLOCKED=false;
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/";
const URLS=Object.freeze({ack:BASE+"hag-sms-ack-worker",campaign:BASE+"hag-campaign-sms"});
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(v);
const reply=status=>new Response(null,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
export function fixedWebhook({lane,rpc,twilio}){
 if(!["inbound","receipts"].includes(lane)||typeof rpc!=="function")throw Error("SMS webhook locked");
 const deny=async()=>{throw Error("Wrong SMS lane");};
 const exact=async(sql,args)=>{
  const expected=lane==="inbound"?"select hag_private.sms_inbound_event($1,$2,$3,$4,$5) as value":"select hag_private.sms_webhook_receipt($1,$2,$3,$4) as value";
  if(sql!==expected||args.length!==(lane==="inbound"?5:4))throw Error("SMS capability denied");
  return {rows:[{value:await rpc(lane==="inbound"?"inbound":"receipt",args)===true}]};
 };
 const handlers=createAuthenticatedWebhook({...twilio,inboundQuery:lane==="inbound"?exact:deny,receiptQuery:lane==="receipts"?exact:deny});
 return lane==="inbound"?handlers.inbound:handlers.status;
}
async function emptyWake(req){
 if(req.headers.has("content-encoding")||req.headers.has("origin")||!/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(req.headers.get("content-type")||""))return false;
 const reader=req.body?.getReader();if(!reader)return false;
 let timer;try{
  const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("deadline")),1000);});
  let size=0;const chunks=[];
  for(;;){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>16)return false;chunks.push(value);}
  const bytes=new Uint8Array(size);let off=0;for(const c of chunks){bytes.set(c,off);off+=c.byteLength;}
  return /^\s*\{\s*\}\s*$/.test(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
 }catch{return false;}finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
}
export function fixedWorker({lane,rpc,provider}){
 if(!Object.hasOwn(URLS,lane)||typeof rpc!=="function"||typeof provider?.send!=="function")throw Error("SMS worker locked");
 return async req=>{
  if(req.url!==URLS[lane]||req.method!=="POST"||!await emptyWake(req))return reply(403);
  try{
   // The public ping contains no proof and does not issue a slot. Only the
   // owner-only scheduler may create a slot; the RPC consumes it atomically.
   let before=performance.now(),j=await rpc(lane+"-take",[]);
   if(j===null)return reply(204);
   if(lane==="campaign"){if(!uuid(j))return reply(503);const ticket=j;before=performance.now();j=await rpc("campaign-start",[ticket]);if(j===null)return reply(204);if(j.ticket!==ticket)return reply(503);}
   if(!uuid(j?.ticket)||!/^\+1[2-9][0-9]{9}$/.test(j.destination||"")||!(lane==="ack"?["legacy","cycle"].includes(j.lane):j.lane==="campaign"&&typeof j.body==="string"))return reply(503);
   let result={outcome:"held",receipt:null,errorCode:null};
   // RPC response must be after commit, and the local monotonic bound covers
   // the entire authorization call. No retry after uncertainty or timeout.
   if(performance.now()-before<5000){try{result=await provider.send(Object.freeze({ticket:j.ticket,lane:j.lane,destination:j.destination,body:lane==="ack"?REGISTERED_CONFIRMATION:j.body}));}catch{}}
   const ok=await rpc(lane+"-finish",[j.ticket,result.outcome,result.receipt,result.errorCode]);
   return reply(ok===true&&result.outcome!=="held"?204:503);
  }catch{return reply(503);}
 };
}
export function packagedFixedRuntime({lane,read,request}){
 return async req=>{
  if(!FIXED_SMS_RUNTIME_UNLOCKED)return reply(503);
  try{
   const rpc=createFixedMachineRpc({mode:"hosted-review",lane,read,request});
   if(lane==="inbound"||lane==="receipts")return await fixedWebhook({lane,rpc,twilio:loadTwilioProfile(read)})(req);
   const provider=createOperationalProvider({mode:"hosted-review",read,transport:request});
   return await fixedWorker({lane,rpc,provider})(req);
  }catch{return reply(503);}
 };
}
