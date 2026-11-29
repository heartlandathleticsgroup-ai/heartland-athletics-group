import {communicationsMode} from "./communications-mode.mjs";
// Isolated signed SMS scheduler contract; no scheduler, listener, or secret in this file.
import {createHmac,timingSafeEqual} from "node:crypto";
import {Buffer} from "node:buffer";
export const SMS_WORKER_URL="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-worker";
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(x);
const keyOk=x=>typeof x==="string"&&/^[a-f0-9]{64}$/.test(x)&&new Set(x).size>=8;
export function smsWorkerSignature({key,epoch,nonce}){
 if(!keyOk(key)||!Number.isSafeInteger(epoch)||!uuid(nonce))throw Error("Invalid worker proof");
 return createHmac("sha256",Buffer.from(key,"hex")).update("hag-sms-worker-v1\nPOST\n"+SMS_WORKER_URL+"\n"+epoch+"\n"+nonce).digest("hex");
}
const response=(status)=>new Response(null,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
export function createSmsWorkerFixture({mode,key,ready,run,clock=Date.now}){
 if(!communicationsMode(mode)||!keyOk(key)||typeof ready!=="function"||typeof run!=="function")throw Error("Worker disabled");
 let busy=false;
 return async req=>{
  try{
   if(req.url!==SMS_WORKER_URL||req.method!=="POST"||req.body!==null||req.headers.has("origin")||req.headers.has("content-encoding"))return response(403);
   const stamp=req.headers.get("x-hag-timestamp"),nonce=req.headers.get("x-hag-nonce"),sig=req.headers.get("x-hag-signature");
   if(!/^\d{10}$/.test(stamp||"")||!uuid(nonce)||!/^[a-f0-9]{64}$/.test(sig||""))return response(403);
   const epoch=Number(stamp),now=Math.floor(clock()/1000);
   if(epoch>now+5||now-epoch>60||!timingSafeEqual(Buffer.from(sig,"hex"),Buffer.from(smsWorkerSignature({key,epoch,nonce}),"hex")))return response(403);
   if(busy)return response(429);
   busy=true;
   try{if(!await ready())return response(503);const outcome=await run(nonce,epoch);return response(outcome==="held"||outcome==="disabled"?503:204);}finally{busy=false;}
  }catch{return response(503);}
 };
}
