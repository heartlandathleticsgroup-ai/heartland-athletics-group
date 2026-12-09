// Locked Auth/Data API client. Only inquiry-specific identities and fixed operations.
import {randomUUID} from "node:crypto";
import {INQUIRY_HOSTED_RUNTIME_ENABLED} from "./release-flags.mjs";
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co",AUTH=BASE+"/auth/v1/token?grant_type=password",RPC=BASE+"/rest/v1/rpc/hag_native_inquiry_machine";
const ops=Object.freeze({ingress:Object.freeze({admit:7}),worker:Object.freeze({claim:0,authorize:2,finish:2}),broker:Object.freeze({broker:2})});
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const unavailable=()=>Error("Inquiry identity unavailable or outcome uncertain");
export function createInquiryAuthExecutor({mode,kind,read,request,clock=Date.now,nonce=randomUUID}={}){
 if((mode!=="isolated"&&!(mode==="hosted-review"&&INQUIRY_HOSTED_RUNTIME_ENABLED))||!Object.hasOwn(ops,kind)||typeof read!=="function"||typeof request!=="function"||request===globalThis.fetch)throw unavailable();
 let token=null,until=0,pending=null,holdUntil=0;
 async function post(url,headers,body,max){
  const ctl=new AbortController();let timer,reader;
  const stop=new Promise((_,reject)=>{timer=setTimeout(()=>{ctl.abort();reject(unavailable());},4000);});
  try{
   const r=await Promise.race([request(url,{method:"POST",headers:{"Content-Type":"application/json",...headers},body:JSON.stringify(body),signal:ctl.signal,redirect:"error",credentials:"omit",cache:"no-store"}),stop]);
   if(r.status!==200||r.redirected||!r.body)throw unavailable();
   reader=r.body.getReader();let size=0;const parts=[];
   for(;;){const {done,value}=await Promise.race([reader.read(),stop]);if(done)break;size+=value.byteLength;if(size>max)throw unavailable();parts.push(value);}
   const bytes=new Uint8Array(size);let at=0;for(const p of parts){bytes.set(p,at);at+=p.byteLength;}
   return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  }catch{throw unavailable();}finally{clearTimeout(timer);ctl.abort();if(reader)void reader.cancel().catch(()=>{});}
 }
 async function getToken(pub){
  if(token&&clock()<until)return token;if(clock()<holdUntil)throw unavailable();if(pending)return pending;
  pending=(async()=>{try{
   const prefix="HAG_INQUIRY_"+kind.toUpperCase()+"_MACHINE_",email=read(prefix+"EMAIL"),password=read(prefix+"PASSWORD");
   if(typeof email!=="string"||email.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||typeof password!=="string"||password.length<32||password.length>128)throw unavailable();
   const started=clock(),r=await post(AUTH,{apikey:pub},{email,password},32768);
   if(typeof r?.access_token!=="string"||r.access_token.length>8192||!/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(r.access_token)||!Number.isInteger(r.expires_in)||r.expires_in<60||r.expires_in>86400)throw unavailable();
   token=r.access_token;until=started+Math.min(r.expires_in*1000-30000,600000);if(clock()>=until)throw unavailable();return token;
  }catch{token=null;until=0;holdUntil=clock()+30000;throw unavailable();}})();
  try{return await pending;}finally{pending=null;}
 }
 return async(op,args)=>{
  if(!Object.hasOwn(ops[kind],op)||!Array.isArray(args)||args.length!==ops[kind][op]||args.some((x,i)=>typeof x!=="string"&&!(op==="admit"&&i===3&&x===null)&&!((op==="broker"||op==="authorize")&&i===1&&Number.isSafeInteger(x)&&x>=0)))throw unavailable();
  const payload=JSON.parse(JSON.stringify(args));if(new TextEncoder().encode(JSON.stringify(payload)).length>22000)throw unavailable();
  const pub=read("HAG_PROJECT_PUBLISHABLE_KEY");if(typeof pub!=="string"||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(pub))throw unavailable();
  const bearer=await getToken(pub),p_nonce=nonce(),p_epoch=Math.floor(clock()/1000);if(!uuid(p_nonce)||!Number.isSafeInteger(p_epoch))throw unavailable();
  try{return await post(RPC,{apikey:pub,Authorization:"Bearer "+bearer},{p_lane:kind,p_op:op,p_nonce,p_epoch,p_args:payload},32768);}
  catch{token=null;until=0;holdUntil=clock()+30000;throw unavailable();}
 };
}
