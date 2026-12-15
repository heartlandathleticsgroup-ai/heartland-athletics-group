import {createHash} from "node:crypto";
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
export function fixedWorker({lane,rpc,provider,clock=()=>performance.now()}){
 if(lane!=="ack"||typeof rpc!=="function"||typeof provider?.send!=="function")throw Error("SMS worker locked");
 return async req=>{
  if(req.url!==URLS[lane]||req.method!=="POST"||!await emptyWake(req))return reply(403);
  try{
   // The public ping contains no proof and does not issue a slot. Only the
   // owner-only scheduler may create a slot; the RPC consumes it atomically.
   const j=await rpc("ack-pilot-take",[]);
   if(j===null)return reply(204);
   if(!uuid(j?.ticket))return reply(503);
   let result={outcome:"held",receipt:null,errorCode:null};
   if(j.lane==="cycle"&&/^\+1[2-9][0-9]{9}$/.test(j.destination||"")){
    try{
     const before=clock(),p=await rpc("ack-preflight",[j.ticket]);
     const digest=createHash("sha256").update(REGISTERED_CONFIRMATION,"utf8").digest("hex");
     if(p?.ticket===j.ticket&&p.destination===j.destination&&p.digest===digest&&Number.isSafeInteger(p.remainingMs)&&p.remainingMs>=5000&&p.remainingMs<=30000){
      // Subtract the entire RPC round trip and transport deadline, not wall-clock skew.
      const deadline=before+p.remainingMs,validitySeconds=Math.min(60,Math.floor((deadline-clock()-4000)/1000));
      const guard=()=>clock()+3000+validitySeconds*1000<deadline;
      if(validitySeconds>=1&&guard())result=await provider.send(Object.freeze({ticket:j.ticket,lane:j.lane,destination:j.destination,body:REGISTERED_CONFIRMATION,validitySeconds,guard}));
     }
    }catch{}
   }
   const ok=await rpc(lane+"-finish",[j.ticket,result.outcome,result.receipt,result.errorCode]);
   return reply(ok===true&&result.outcome!=="held"?204:503);
  }catch{return reply(503);}
 };
}
