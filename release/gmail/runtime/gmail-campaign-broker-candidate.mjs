import {communicationsMode} from "./communications-mode.mjs";
// Review-only campaign Gmail grant broker. No credential storage, environment
// lookup, real transport, refresh-token response or public route.
import {Buffer} from "node:buffer";
const TOKEN_URL="https://oauth2.googleapis.com/token";
const SCOPE="https://www.googleapis.com/auth/gmail.send";
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(x);
const safe=x=>typeof x==="string"&&x.length>=16&&x.length<=4096&&/^[A-Za-z0-9._~+\/-]+=*$/.test(x);
export const GMAIL_CAMPAIGN_BROKER_UNLOCKED=false;
export function disabledGmailCampaignBroker(){return async()=>null;}
function deadline(fn,ms){
 let timer;return Promise.race([Promise.resolve().then(fn),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Deadline")),ms);})]).finally(()=>clearTimeout(timer));
}
export function createGmailCampaignBrokerFixture({mode,credentialSource,vaultFor,fetchFixture,clientId,clientSecret,timeout=3000}){
 if(!communicationsMode(mode)||[credentialSource,vaultFor,fetchFixture].some(x=>typeof x!=="function")||fetchFixture===globalThis.fetch||typeof clientId!=="string"||!/^[A-Za-z0-9._-]+\.apps\.googleusercontent\.com$/.test(clientId)||!safe(clientSecret)||!Number.isInteger(timeout)||timeout<1||timeout>5000)throw Error("Gmail broker disabled");
 let busy=false;
 return async request=>{
  if(busy||!uuid(request?.ticket)||!Number.isSafeInteger(request.generation)||request.generation<0)return null;
  busy=true;
  const controller=new AbortController();
  try{
   // Future broker identity may read only a ticket-bound reviewed encrypted
   // record. Never give the general campaign executor credential access.
   const row=await deadline(()=>credentialSource(Object.freeze({ticket:request.ticket,generation:request.generation})),timeout);
   if(!row||row.ticket!==request.ticket||row.generation!==request.generation||row.scope!==SCOPE||typeof row.credential!=="string"||row.credential.length>16384||typeof row.key_version!=="string"||!/^[A-Za-z0-9_-]{1,32}$/.test(row.key_version))return null;
   const vault=vaultFor(row.key_version);
   if(!vault||vault.version!==row.key_version||typeof vault.open!=="function")return null;
   const refresh=vault.open(row.credential,"refresh")?.token;
   if(!safe(refresh))return null;
   const grant=await deadline(async()=>{
    const r=await fetchFixture(TOKEN_URL,{method:"POST",redirect:"error",credentials:"omit",cache:"no-store",referrerPolicy:"no-referrer",signal:controller.signal,headers:{"Content-Type":"application/x-www-form-urlencoded"},body:new URLSearchParams({client_id:clientId,client_secret:clientSecret,grant_type:"refresh_token",refresh_token:refresh}).toString()});
    if(r.status!==200||r.redirected||!r.body)return null;
    const reader=r.body.getReader(),parts=[];let size=0;
    try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>32768)return null;parts.push(value);}}
    finally{void reader.cancel().catch(()=>{});}
    return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(Buffer.concat(parts)));
   },timeout);
   // OAuth refresh may omit scope when unchanged; only accept that omission
   // for a verified stored send-only grant. Never persist unexpected rotation.
   if(!grant||!safe(grant.access_token)||typeof grant.token_type!=="string"||grant.token_type.toLowerCase()!=="bearer"||grant.scope!==undefined&&grant.scope!==SCOPE||grant.refresh_token!==undefined||!Number.isInteger(grant.expires_in)||grant.expires_in<1||grant.expires_in>3600)return null;
   return Object.freeze({generation:request.generation,scope:SCOPE,accessToken:grant.access_token,expiresIn:grant.expires_in});
  }catch{return null;}finally{controller.abort();busy=false;}
 };
}
