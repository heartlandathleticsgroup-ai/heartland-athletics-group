// Unpublished functional communications assembly; no side effects on import.
// Existing welcome/preferences and admin authentication are not replaced.
import {communicationsMode,COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED} from "./communications-mode.mjs";
import {createFunctionalCampaignFixture} from "./functional-campaign-runtime-candidate.mjs";
import {createSmsRuntimeFixture} from "./twilio-runtime-candidate.mjs";
import {createCredentialVault} from "./backend.mjs";
import {canonicalSmsRequest} from "./twilio-edge-candidate.mjs";
const base="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/";
const routes=Object.freeze({email:"hag-campaign-email",sms:"hag-campaign-sms",ack:"hag-sms-worker"});
const unavailable=()=>new Response(null,{status:503,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
const denied=()=>new Response(null,{status:403,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
export function disabledCommunications(){
 return Object.freeze({email:async()=>unavailable(),sms:async()=>unavailable(),ack:async()=>unavailable(),inbound:async()=>unavailable(),status:async()=>unavailable(),join:async()=>{throw Error("SMS enrollment disabled");},close:async()=>{}});
}
// pg_net sends a JSON object, not a bodyless POST. Accept only the fixed,
// empty object (or the existing bodyless contract), then discard it before
// the signed handler. Never forward arbitrary work or transport headers.
export async function canonicalWorker(req,kind){
 if(!Object.hasOwn(routes,kind))throw Error("Unknown worker");
 const target=new URL(base+routes[kind]),u=new URL(req.url);
 if(req.method!=="POST"||u.search||u.hash||u.username||u.password||req.headers.has("origin")||req.headers.has("content-encoding")||(u.pathname!==target.pathname&&u.pathname!=="/"+routes[kind])||(u.pathname===target.pathname&&u.origin!==target.origin))throw Error("Invalid worker route");
 if(req.body!==null){
  if(req.headers.get("content-type")!=="application/json")throw Error("Invalid worker body type");
  const length=req.headers.get("content-length");
  if(length!==null&&length!=="2")throw Error("Invalid worker body length");
  const reader=req.body.getReader();let timer;const bytes=[];
  try{
   const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Worker body timeout")),1000);});
   while(true){
    const {done,value}=await Promise.race([reader.read(),deadline]);
    if(done)break;
    if(bytes.length+value.byteLength>2)throw Error("Invalid worker body length");
    for(const byte of value)bytes.push(byte);
   }
   if(bytes.length!==2||bytes[0]!==123||bytes[1]!==125)throw Error("Invalid worker body");
  }finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
 }
 const headers=new Headers(req.headers);
 headers.delete("content-length");headers.delete("content-type");headers.delete("transfer-encoding");
 return new Request(target.href,{method:"POST",headers});
}
const keyOk=k=>typeof k==="string"&&/^[0-9a-f]{64}$/.test(k)&&new Set(k).size>=8;
export function createIntegratedCommunications({mode,config,postgres,fetcher,clock=Date.now}){
 if(!communicationsMode(mode)||config?.runtime!==mode||typeof postgres!=="function"||typeof fetcher!=="function"||fetcher===globalThis.fetch)throw Error("Communications runtime disabled");
 const sms=config.sms,campaign=config.campaign;
 const keys=[config.vault?.key,sms?.joinKey,sms?.workerKey,campaign?.keys?.email,campaign?.keys?.sms];
 if(keys.some(k=>!keyOk(k))||new Set(keys).size!==keys.length)throw Error("Independent private keys required");
 const kinds={sms:["intake","inbound","dispatch","receipts"],campaign:["email","sms","broker","receipts"]};
 const urls=[];
 for(const lane of Object.keys(kinds))for(const kind of kinds[lane]){
  const value=config[lane]?.database?.[kind];
  if(typeof value!=="string")throw Error("Missing restricted database identity");
  const u=new URL(value);
  if(mode==="release-candidate"&&(u.hostname!=="aws-1-us-east-2.pooler.supabase.com"||!/^[0-9a-f]{64}$/.test(u.password)))throw Error("Unexpected provisioned database endpoint");
  urls.push(value);
 }
 if(new Set(urls).size!==8||new Set(urls.map(x=>new URL(x).password)).size!==8)throw Error("Distinct restricted database credentials required");
 const vault=createCredentialVault(config.vault);
 const twilio={accountSid:sms.accountSid,serviceSid:sms.serviceSid,number:sms.number,authToken:sms.authToken,apiKeySid:sms.apiKeySid,apiSecret:sms.apiSecret};
 if(mode==="release-candidate"&&sms.number!=="+18339470815")throw Error("Unexpected HAG sender");
 // Existing scoped broker is the only campaign lane permitted to obtain a
 // ticket-bound encrypted refresh grant. Decrypt using the existing format.
 // No vault data, plaintext refresh token or provider response reaches a handler response.
 const smsRuntime=createSmsRuntimeFixture({mode,config:{...sms,runtime:mode,ca:config.ca},postgres,fetchFixture:fetcher});
 const campaignRuntime=createFunctionalCampaignFixture({mode,config:{...campaign,ca:config.ca,twilio,clientId:config.clientId,clientSecret:config.clientSecret},postgres,fetchFixture:fetcher,vaultFor:v=>v===vault.version?vault:null,clock});
 const worker=(flag,kind,fn)=>async req=>{
  if(flag!==true)return unavailable();
  let canonical;try{canonical=await canonicalWorker(req,kind);}catch{return denied();}
  try{return await fn(canonical);}catch{return unavailable();}
 };
 return Object.freeze({
  email:worker(config.flags?.campaignEmail,"email",campaignRuntime.email),
  sms:worker(config.flags?.campaignSms,"sms",campaignRuntime.sms),
  ack:worker(sms.dispatch,"ack",smsRuntime.worker),
  inbound:async req=>config.flags?.inbound===true?await smsRuntime.inbound(req):unavailable(),
  // Exactly one signed receipt route. The installed campaign receipt procedure
  // dispatches bound acknowledgment/campaign SIDs and quarantines early events.
  // Never call both receipt handlers for a single callback.
  status:async req=>{
   if(config.flags?.receipts!==true)return unavailable();
   let canonical;try{canonical=canonicalSmsRequest(req,"status");}catch{return denied();}
   try{return await campaignRuntime.smsStatus(canonical);}catch{return unavailable();}
  },
  join:async data=>{if(sms.enrollment!==true)throw Error("SMS enrollment disabled");return smsRuntime.join(data);},
  close:async()=>{await Promise.allSettled([smsRuntime.close(),campaignRuntime.close()]);}
 });
}
// Independent email campaign lane. It never reads or constructs SMS dependencies.
export function createEmailOnlyCommunications({mode,config,postgres,fetcher,clock=Date.now}){
 if(!communicationsMode(mode)||config?.runtime!==mode||typeof postgres!=="function"||typeof fetcher!=="function"||fetcher===globalThis.fetch)throw Error("Communications runtime disabled");
 if(config.flags?.campaignEmail!==true)return disabledCommunications();
 const campaign=config.campaign,keys=[config.vault?.key,campaign?.keys?.email];
 if(keys.some(k=>!keyOk(k))||new Set(keys).size!==2)throw Error("Independent private keys required");
 const database=Object.fromEntries(["email","broker"].map(kind=>{
  const value=campaign?.database?.[kind];
  if(typeof value!=="string")throw Error("Missing email database identity");
  const u=new URL(value);
  if(mode==="release-candidate"&&(u.hostname!=="aws-1-us-east-2.pooler.supabase.com"||!/^[0-9a-f]{64}$/.test(u.password)))throw Error("Unexpected provisioned database endpoint");
  return [kind,value];
 }));
 if(new Set(Object.values(database).map(x=>new URL(x).password)).size!==2)throw Error("Distinct email database credentials required");
 const vault=createCredentialVault(config.vault);
 const runtime=createFunctionalCampaignFixture({mode,config:{database,keys:{email:campaign.keys.email},ca:config.ca,clientId:config.clientId,clientSecret:config.clientSecret},postgres,fetchFixture:fetcher,vaultFor:v=>v===vault.version?vault:null,clock,emailOnly:true});
 return Object.freeze({...disabledCommunications(),email:async req=>{
  let canonical;try{canonical=await canonicalWorker(req,"email");}catch{return denied();}
  try{return await runtime.email(canonical);}catch{return unavailable();}
 },close:runtime.close});
}
export {COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED};
