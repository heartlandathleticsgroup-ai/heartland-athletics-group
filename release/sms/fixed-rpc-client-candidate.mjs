// Locked Data API transport, no direct PostgreSQL, no service-role key.
import {createHmac,randomUUID} from "node:crypto";
export const FIXED_MACHINE_RPC_UNLOCKED=false;
const URL="https://unrqbfngcgvqnytxbtgj.supabase.co/rest/v1/rpc/hag_sms_fixed_machine";
const operations=Object.freeze({inbound:["inbound"],receipts:["receipt"],ack:["ack-take","ack-finish"],campaign:["campaign-take","campaign-start","campaign-finish"]});
const source=Object.freeze({inbound:"HAG_SMS_TWILIO_AUTH_TOKEN",receipts:"HAG_SMS_TWILIO_AUTH_TOKEN",ack:"HAG_SMS_TWILIO_API_KEY_SECRET",campaign:"HAG_SMS_TWILIO_API_KEY_SECRET"});
export function deriveLaneKey(lane,secret){
 if(!Object.hasOwn(source,lane)||typeof secret!=="string"||!/^[A-Za-z0-9]{32}$/.test(secret))throw Error("RPC configuration rejected");
 return createHmac("sha256",secret).update("HAG fixed SMS RPC v1:"+lane,"utf8").digest();
}
export function createFixedMachineRpc({mode,lane,read,request,clock=Date.now,nonce=randomUUID}){
 if(mode!=="isolated-acceptance"&&(mode!=="hosted-review"||!FIXED_MACHINE_RPC_UNLOCKED)||!Object.hasOwn(operations,lane)||typeof read!=="function"||typeof request!=="function"||(mode==="isolated-acceptance"&&request===globalThis.fetch))throw Error("SMS RPC locked");
 let key,pub;try{key=deriveLaneKey(lane,read(source[lane]));pub=read("HAG_PROJECT_PUBLISHABLE_KEY");if(!/^sb_publishable_[A-Za-z0-9_-]+$/.test(pub||""))throw Error();}catch{throw Error("RPC configuration rejected");}
 return async(op,args)=>{
  if(!operations[lane].includes(op)||!Array.isArray(args)||args.some(x=>x!==null&&typeof x!=="string"))throw Error("SMS RPC capability denied");
  const p_payload=JSON.stringify(args),p_epoch=Math.floor(clock()/1000),p_nonce=nonce();
  if(new TextEncoder().encode(p_payload).length>8192||!Number.isSafeInteger(p_epoch)||!/^[0-9a-f-]{36}$/.test(p_nonce))throw Error("SMS RPC capability denied");
  const p_mac=createHmac("sha256",key).update(["hag-sms-rpc-v1",lane,op,p_nonce,p_epoch,p_payload].join("\n"),"utf8").digest("hex");
  const c=new AbortController();let timer,reader;
  try{
   const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>{c.abort();reject(Error("deadline"));},4000);});
   return await Promise.race([(async()=>{
    const res=await request(URL,{method:"POST",headers:{apikey:pub,"Content-Type":"application/json"},body:JSON.stringify({p_lane:lane,p_op:op,p_nonce,p_epoch,p_payload,p_mac}),signal:c.signal,redirect:"error",credentials:"omit",cache:"no-store"});
    if(res.status!==200||res.redirected||!res.body)throw Error("response");
    reader=res.body.getReader();const parts=[];let size=0;for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>8192)throw Error("size");parts.push(value);}
    const bytes=new Uint8Array(size);let i=0;for(const p of parts){bytes.set(p,i);i+=p.length;}return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
   })(),deadline]);
  }catch{throw Error("SMS RPC unavailable or outcome uncertain");}finally{clearTimeout(timer);c.abort();if(reader)void reader.cancel().catch(()=>{});}
 };
}
