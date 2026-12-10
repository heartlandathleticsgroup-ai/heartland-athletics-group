// Standard Supabase Auth password grant + short-lived user JWT. No Vault key transport,
// custom SQL login, service role or provider credential reuse. Locked by default.
import {randomUUID} from "node:crypto";
export const NATIVE_SMS_MACHINE_UNLOCKED=false;
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co";
const AUTH=BASE+"/auth/v1/token?grant_type=password";
const RPC=BASE+"/rest/v1/rpc/hag_sms_native_machine";
const ops=Object.freeze({inbound:["inbound"],receipts:["receipt"],ack:["ack-take","ack-finish"],campaign:["campaign-take","campaign-start","campaign-finish"]});
const jwt=/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
export function createNativeMachineRpc({mode,lane,read,request,clock=Date.now,nonce=randomUUID}){
 if(mode!=="isolated-acceptance"&&(mode!=="hosted-review"||!NATIVE_SMS_MACHINE_UNLOCKED)||!Object.hasOwn(ops,lane)||typeof read!=="function"||typeof request!=="function"||(mode==="isolated-acceptance"&&request===globalThis.fetch))throw Error("SMS machine locked");
 let token=null,validUntil=0,pending=null,holdUntil=0;
 const report=code=>{if(mode==="hosted-review")console.warn("HAG_SMS_"+code);};
 async function post(url,headers,body,max){
  const c=new AbortController();let timer,reader;
  const stop=new Promise((_,reject)=>{timer=setTimeout(()=>{c.abort();reject(Error("deadline"));},4000);});
  try{
   const r=await Promise.race([request(url,{method:"POST",headers:{"Content-Type":"application/json",...headers},body:JSON.stringify(body),signal:c.signal,redirect:"error",credentials:"omit",cache:"no-store"}),stop]);
   if(r.status!==200||r.redirected||!r.body)throw Error("request");
   reader=r.body.getReader();const chunks=[];let size=0;for(;;){const {done,value}=await Promise.race([reader.read(),stop]);if(done)break;size+=value.byteLength;if(size>max)throw Error("size");chunks.push(value);}
   const bytes=new Uint8Array(size);let at=0;for(const p of chunks){bytes.set(p,at);at+=p.byteLength;}return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  }catch{throw Error("SMS machine unavailable or outcome uncertain");}finally{clearTimeout(timer);c.abort();if(reader)void reader.cancel().catch(()=>{});}
 }
 function publishable(){const p=read("HAG_PROJECT_PUBLISHABLE_KEY")??"sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon"; /* Existing public website key; not a privileged credential. */if(!/^sb_publishable_[A-Za-z0-9_-]+$/.test(p||"")){report("PUBLIC_KEY_CONFIGURATION");throw Error("SMS machine configuration rejected");}return p;}
 async function getToken(pub){
  if(token&&clock()<validUntil)return token;
  if(clock()<holdUntil)throw Error("SMS machine authentication held");
  if(pending)return pending;
  pending=(async()=>{
   try{
    const email=read("HAG_SMS_MACHINE_EMAIL"),password=read("HAG_SMS_MACHINE_PASSWORD");
    if(typeof email!=="string"||email.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||typeof password!=="string"||password.length<32||password.length>128){report("MACHINE_LOGIN_CONFIGURATION");throw Error("configuration");}
    const started=clock(),r=await post(AUTH,{apikey:pub},{email,password},32768);
    if(typeof r?.access_token!=="string"||r.access_token.length>8192||!jwt.test(r.access_token)||!Number.isInteger(r.expires_in)||r.expires_in<60||r.expires_in>86400)throw Error("token");
    token=r.access_token;validUntil=started+Math.min(r.expires_in*1000-30000,600000);if(clock()>=validUntil)throw Error("expired");return token;
   }catch{token=null;validUntil=0;holdUntil=clock()+30000;report("AUTH_UNAVAILABLE");throw Error("SMS machine authentication unavailable");}
  })();
  try{return await pending;}finally{pending=null;}
 }
 return async(op,args)=>{
  if(!ops[lane].includes(op)||!Array.isArray(args)||args.some(x=>x!==null&&typeof x!=="string"))throw Error("SMS capability denied");
  const p_payload=JSON.stringify(args);if(new TextEncoder().encode(p_payload).length>8192)throw Error("SMS capability denied");
  const pub=publishable(),bearer=await getToken(pub),p_nonce=nonce(),p_epoch=Math.floor(clock()/1000);
  if(!/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(p_nonce)||!Number.isSafeInteger(p_epoch))throw Error("SMS capability denied");
  // No password, refresh token, provider credential or derived key in the RPC body.
  try{return await post(RPC,{apikey:pub,Authorization:"Bearer "+bearer},{p_lane:lane,p_op:op,p_nonce,p_epoch,p_payload},8192);}
  catch{token=null;validUntil=0;report("RPC_UNAVAILABLE");throw Error("SMS machine unavailable or outcome uncertain");}
 };
}
