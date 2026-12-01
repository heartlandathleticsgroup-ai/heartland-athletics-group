// Alternative transport candidate. No CLI, listener, environment access,
// workflow, production mode, network permission, or automatic retry.
// Tests inject a fetch double and use the existing signed welcome handler.
import {randomUUID} from "node:crypto";
import {WORKER_URL,workerSignature} from "./runtime/signed-worker-candidate.mjs";
const outcomes=new Set(["empty","accepted-not-delivered","ambiguous-hold-no-resend","not-reserved","authorization-required","permanent-or-configuration-review","hold-quota-or-policy-review","unavailable","key-unavailable"]);
export async function attemptWelcome({mode,key,transport,clock=Date.now,nonce=randomUUID}={}){
 if(mode!=="isolated-acceptance"||typeof transport!=="function")return "disabled";
 let timestamp,id,signature;
 try{
  timestamp=Math.floor(clock()/1000);id=nonce();
  if(!Number.isSafeInteger(timestamp)||timestamp<1000000000||timestamp>9999999999)return "configuration-unavailable";
  signature=workerSignature({key,timestamp,nonce:id});
 }catch{return "configuration-unavailable";}
 const abort=new AbortController();
 let timer,reader;
 try{
  const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>{abort.abort();reject(Error("timeout"));},5000);});
  const response=await Promise.race([transport(WORKER_URL,{method:"POST",headers:{"Content-Type":"application/json","x-hag-timestamp":String(timestamp),"x-hag-nonce":id,"x-hag-signature":signature},body:"{}",redirect:"error",credentials:"omit",cache:"no-store",signal:abort.signal}),deadline]);
  if(response.status===503)return "worker-unavailable";
  if(response.status===409)return "no-admission";
  if(response.status!==200)return "worker-rejected";
  reader=response.body?.getReader();
  if(!reader)return "response-review";
  let size=0;const chunks=[];
  while(true){
   const {done,value}=await Promise.race([reader.read(),deadline]);
   if(done)break;
   size+=value.byteLength;if(size>512)return "response-review";chunks.push(value);
  }
  const bytes=new Uint8Array(size);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.byteLength;}
  const result=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  return result?.ok===true&&outcomes.has(result.outcome)?result.outcome:"response-review";
 }catch{return "transport-review";}
 finally{clearTimeout(timer);abort.abort();if(reader)void reader.cancel().catch(()=>{});}
}
