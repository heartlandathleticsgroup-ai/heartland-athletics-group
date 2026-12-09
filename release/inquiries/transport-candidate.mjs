// Isolated transport composition. No hosted activation or environment lookup.
import {createHash} from "node:crypto";
import {createInquiryIngress} from "./ingress-candidate.mjs";
import {INQUIRY_HOSTED_RUNTIME_ENABLED} from "./release-flags.mjs";
const SITEVERIFY="https://challenges.cloudflare.com/turnstile/v0/siteverify";
const HOSTS=new Set(["heartlandathleticsgroup.com","www.heartlandathleticsgroup.com"]);
const SHA=v=>createHash("sha256").update(v,"utf8").digest("hex");
export async function boundedJson(request,url,init,ms=5000){
 const ctl=new AbortController();let timer;
 try{
  return await Promise.race([(async()=>{
   const r=await request(url,{...init,redirect:"manual",credentials:"omit",cache:"no-store",signal:ctl.signal});
   if(r.status!==200||r.redirected||!r.body)return null;
   const reader=r.body.getReader(),parts=[];let size=0;
   try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>32768)return null;parts.push(value);}}
   finally{void reader.cancel().catch(()=>{});}
   const bytes=new Uint8Array(size);let off=0;for(const p of parts){bytes.set(p,off);off+=p.byteLength;}
   return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  })(),new Promise((_,reject)=>{timer=setTimeout(()=>{ctl.abort();reject(Error("Deadline"));},ms)})]);
 }catch{return null;}finally{clearTimeout(timer);ctl.abort();}
}
export function createInquiryTransport({mode,secret,request,execute,now=Date.now,endpoint="same-origin"}={}){
 if((mode!=="isolated"&&!(mode==="hosted-review"&&INQUIRY_HOSTED_RUNTIME_ENABLED))||typeof secret!=="string"||!secret||typeof request!=="function"||request===globalThis.fetch||typeof execute!=="function")return createInquiryIngress();
 return async req=>{
  let digest=null;
  const handler=createInquiryIngress({mode:"isolated",endpoint,verifyChallenge:async token=>{
   const host=new URL(req.headers.get("origin")).hostname;if(!HOSTS.has(host))return false;
   const r=await boundedJson(request,SITEVERIFY,{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({secret,response:token})});
   const ts=Date.parse(r?.challenge_ts),t=now();
   if(r?.success!==true||r.hostname!==host||r.action!=="hag_inquiry"||!Number.isFinite(ts)||ts<t-300000||ts>t+5000)return false;
   digest=SHA(token);return true;
  },persist:async i=>{
   if(!digest)return false;
   const r=await execute("admit",[i.requestId,i.name,i.email,i.phone,i.interest,i.message,digest]);
   return r===true;
  }});
  return handler(req);
 };
}
