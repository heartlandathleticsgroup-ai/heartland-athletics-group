// Locked hosted candidate. Separate outbound API key, never the account auth token.
import {TWILIO_PROFILE,REGISTERED_CONFIRMATION} from "./twilio-profile-candidate.mjs";
import {STATUS_URL} from "./webhook-candidate.mjs";
export const SMS_OPERATIONAL_PROVIDER_UNLOCKED=true;
export const OUTBOUND_NAMES=Object.freeze({accountSid:"HAG_SMS_TWILIO_ACCOUNT_SID",serviceSid:"HAG_SMS_TWILIO_SERVICE_SID",number:"HAG_SMS_TWILIO_NUMBER",apiKeySid:"HAG_SMS_TWILIO_API_KEY_SID",apiSecret:"HAG_SMS_TWILIO_API_KEY_SECRET"});
const sid=(v,p)=>typeof v==="string"&&new RegExp("^"+p+"[a-fA-F0-9]{32}$").test(v);
const phone=v=>typeof v==="string"&&/^\+1[2-9][0-9]{9}$/.test(v);
const held=()=>({outcome:"held",receipt:null,errorCode:null});
export function outboundConfig(read){
 try{
  const c=Object.fromEntries(Object.entries(OUTBOUND_NAMES).map(([k,n])=>[k,read(n)]));
  if(!sid(c.accountSid,"AC")||c.serviceSid!==TWILIO_PROFILE.serviceSid||c.number!==TWILIO_PROFILE.number||!sid(c.apiKeySid,"SK")||typeof c.apiSecret!=="string"||!/^[A-Za-z0-9]{32}$/.test(c.apiSecret))throw Error();
  return Object.freeze(c);
 }catch{throw Error("SMS outbound configuration rejected");}
}
export function createOperationalProvider({mode,read,transport,deadlineMs=3000,native=false}){
 if(mode==="hosted-review"&&native!==true)throw Error("Native handoff required");
 if(mode!=="isolated-acceptance"&&(mode!=="hosted-review"||!SMS_OPERATIONAL_PROVIDER_UNLOCKED))throw Error("SMS provider locked");
 if(typeof transport!=="function"||(mode==="isolated-acceptance"&&transport===globalThis.fetch)||!Number.isInteger(deadlineMs)||deadlineMs<1||deadlineMs>3000)throw Error("SMS provider locked");
 const c=outboundConfig(read),base="https://api.twilio.com/2010-04-01/Accounts/"+c.accountSid+"/Messages";
 async function request(url,method,body,guard){
  const controller=new AbortController();let timer,reader;
  const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>{reject(Error("deadline"));controller.abort();},deadlineMs);});
  try{
   const res=await Promise.race([Promise.resolve().then(()=>{const options={method,redirect:"error",credentials:"omit",cache:"no-store",signal:controller.signal,headers:{Authorization:"Basic "+btoa(c.apiKeySid+":"+c.apiSecret),Accept:"application/json",...(method==="POST"?{"Content-Type":"application/x-www-form-urlencoded"}:{})},...(body?{body}:{})};
    if(method==="POST"&&guard?.()!==true)throw Error("Expired");
    return transport(url,options);
   }),timeout]);
   if(![200,201,400].includes(res.status)||res.redirected||!res.body||!/^application\/json(?:\s*;|$)/i.test(res.headers.get("content-type")||""))return null;
   reader=res.body.getReader();let size=0;const chunks=[];
   for(;;){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>32768)return null;chunks.push(value);}
   const bytes=new Uint8Array(size);let i=0;for(const chunk of chunks){bytes.set(chunk,i);i+=chunk.byteLength;}
   return {status:res.status,body:JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes))};
  }catch{return null;}finally{clearTimeout(timer);controller.abort();if(reader)void reader.cancel().catch(()=>{});}
 }
 const exact=(m,d)=>sid(m?.sid,"SM")&&m.account_sid===c.accountSid&&m.messaging_service_sid===c.serviceSid&&m.from===c.number&&m.to===d;
 return Object.freeze({
  async send(m){
   if(!phone(m?.destination)||typeof m.body!=="string"||new TextEncoder().encode(m.body).length>650||!["legacy","cycle","campaign"].includes(m.lane)||((m.lane==="legacy"||m.lane==="cycle")?m.body!==REGISTERED_CONFIRMATION:!m.body.startsWith("Heartland Athletics Group: ")||!m.body.endsWith(" Reply STOP to opt out. HELP for help.")))return held();
   if((mode!=="isolated-acceptance"&&!native)||!Object.isFrozen(m)||typeof m.guard!=="function"||
      !Number.isInteger(m.validitySeconds)||m.validitySeconds<1||m.validitySeconds>26)return held();
   const r=await request(base+".json","POST",new URLSearchParams({To:m.destination,From:c.number,MessagingServiceSid:c.serviceSid,Body:m.body,StatusCallback:STATUS_URL,ValidityPeriod:String(m.validitySeconds)}).toString(),m.guard);
   if(r?.status===400&&[21610,30630].includes(r.body?.code))return {outcome:"provider-blocked",receipt:null,errorCode:String(r.body.code)};
   if(r?.status!==201||!exact(r.body,m.destination))return held();
   return {outcome:"accepted",receipt:r.body.sid,errorCode:null};
  },
  async lookup(s,d){
   if(!sid(s,"SM")||!phone(d))return null;
   const r=await request(base+"/"+s+".json","GET");
   if(r?.status!==200||r.body?.sid!==s||!exact(r.body,d)||!["accepted","queued","sending","sent","delivered","undelivered","failed","canceled"].includes(r.body.status))return null;
   const errorCode=r.body.error_code==null?null:String(r.body.error_code);
   if(errorCode!==null&&!/^\d{1,8}$/.test(errorCode))return null;
   return {messageSid:s,destination:d,status:r.body.status,errorCode};
  }
 });
}
