import {communicationsMode} from "./communications-mode.mjs";
// Provider wire contracts, review-only. No real fetch, secret lookup or hosted entrypoint.
import {Buffer} from "node:buffer";
import {encodeCampaignMime} from "./campaign-mime-fixture.mjs";
import {STATUS_URL} from "./twilio-status-candidate.mjs";
import {smsSegments} from "../../../admin/campaign-preview.mjs";
export const PROVIDER_RUNTIME_UNLOCKED=false;
const GMAIL="https://gmail.googleapis.com/gmail/v1/users/me/messages/send";
const SCOPE="https://www.googleapis.com/auth/gmail.send";
const sid=(s,p)=>typeof s==="string"&&new RegExp("^"+p+"[a-fA-F0-9]{32}$").test(s);
const ticketOk=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(x);
const goodToken=v=>typeof v==="string"&&v.length>=16&&v.length<=4096&&/^[A-Za-z0-9._~+\/-]+=*$/.test(v);
const held=()=>({status:0,body:null});
async function deadline(fn,timeout){let timer;try{return await Promise.race([Promise.resolve().then(fn),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('Deadline')),timeout);})]);}finally{clearTimeout(timer);}}
async function bounded(fetchFixture,url,headers,body,timeout=5000){
 const controller=new AbortController();let timer;
 try{
  const task=(async()=>{
   const r=await fetchFixture(url,{method:"POST",redirect:"error",credentials:"omit",cache:"no-store",referrerPolicy:"no-referrer",signal:controller.signal,headers,body});
   if(r.redirected||r.status>=300&&r.status<400||!r.body)return held();
   const reader=r.body.getReader(),parts=[];let size=0;
   try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>32768)return held();parts.push(value);}}
   finally{void reader.cancel().catch(()=>{});}
   return {status:r.status,body:JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(Buffer.concat(parts)))};
  })();
  return await Promise.race([task,new Promise((_,reject)=>{timer=setTimeout(()=>{controller.abort();reject(Error("Timeout"));},timeout);})]);
 }catch{return held();}finally{clearTimeout(timer);}
}
export function disabledProviderAdapters(){return Object.freeze({email:async()=>held(),sms:async()=>held()});}
// Dependencies must be injected; no default fetch or access to project environment.
// The broker is an isolated contract, not a provisioned Gmail credential source.
// It must deliver only a short-lived send-only token for the reviewed generation.
export function createProviderWireFixture({mode,fetchFixture,tokenBroker,finalEmailCheck,finalSmsCheck,twilio,timeout=5000,emailOnly=false,encodeEmail=encodeCampaignMime}){
 if(!communicationsMode(mode)||typeof fetchFixture!=="function"||fetchFixture===globalThis.fetch||[tokenBroker,finalEmailCheck].some(x=>typeof x!=="function")||!Number.isInteger(timeout)||timeout<1||timeout>5000||(emailOnly!==true&&(typeof finalSmsCheck!=="function"||!sid(twilio?.accountSid,"AC")||!sid(twilio?.serviceSid,"MG")||!sid(twilio?.apiKeySid,"SK")||typeof twilio?.apiSecret!=="string"||!/^[A-Za-z0-9]{32}$/.test(twilio.apiSecret))))throw Error("Provider runtime disabled");
 return Object.freeze({
  email:async m=>{
   try{
    if(m?.fixtureOnly!==true||!ticketOk(m.ticket)||m.channel!=="email"||!Number.isSafeInteger(m.generation)||m.generation<0||typeof m.raw!=="string"||m.raw.length>65536||!/^[A-Za-z0-9_-]+$/.test(m.raw))return held();
    if(encodeEmail(m,m.ticket)!==m.raw)return held();
    const token=await deadline(()=>tokenBroker(Object.freeze({ticket:m.ticket,generation:m.generation})),timeout);
    if(!token||token.generation!==m.generation||token.scope!==SCOPE||!goodToken(token.accessToken)||!Number.isInteger(token.expiresIn)||token.expiresIn<1||token.expiresIn>3600)return held();
    if(await deadline(()=>finalEmailCheck(m),timeout)!==true)return held();
    const r=await bounded(fetchFixture,GMAIL,{Authorization:"Bearer "+token.accessToken,"Content-Type":"application/json"},JSON.stringify({raw:m.raw}),timeout);
    return r.status===200&&typeof r.body?.id==="string"&&/^[A-Za-z0-9_-]{1,128}$/.test(r.body.id)?{status:200,body:{id:r.body.id}}:held();
   }catch{return held();}
  },
  sms:async m=>{
   if(emailOnly===true)return held();
   try{
    if(m?.channel!=="sms"||!ticketOk(m.ticket)||!/^\+1[2-9][0-9]{9}$/.test(m.destination||"")||typeof m.body!=="string"||!m.body.startsWith("Heartland Athletics Group: ")||!m.body.endsWith(" Reply STOP to opt out. HELP for help.")||Buffer.byteLength(m.body,"utf8")>650||smsSegments(m.body).segments>10)return held();
    if(await deadline(()=>finalSmsCheck(m),timeout)!==true)return held();
    const body=new URLSearchParams({To:m.destination,MessagingServiceSid:twilio.serviceSid,Body:m.body,StatusCallback:STATUS_URL}).toString();
    const r=await bounded(fetchFixture,"https://api.twilio.com/2010-04-01/Accounts/"+twilio.accountSid+"/Messages.json",{Authorization:"Basic "+Buffer.from(twilio.apiKeySid+":"+twilio.apiSecret).toString("base64"),"Content-Type":"application/x-www-form-urlencoded"},body,timeout);
    if(r.status===400&&[21610,30630].includes(r.body?.code))return {status:400,body:{code:r.body.code}};
    if(r.status!==201||!sid(r.body?.sid,"SM")||r.body.account_sid!==twilio.accountSid||r.body.messaging_service_sid!==twilio.serviceSid||r.body.to!==m.destination)return held();
    return {status:201,body:{sid:r.body.sid,account_sid:r.body.account_sid,messaging_service_sid:r.body.messaging_service_sid,to:r.body.to}};
   }catch{return held();}
  }
 });
}
