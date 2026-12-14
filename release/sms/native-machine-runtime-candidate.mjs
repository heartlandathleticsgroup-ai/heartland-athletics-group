// Production candidate stays locked. Reuse accepted signed webhooks, budgeted workers
// and provider integration; change only machine identity and documented runtime routing.
import {createNativeMachineRpc} from "./native-machine-client-candidate.mjs";
import {fixedWebhook,fixedWorker} from "./fixed-rpc-runtime-candidate.mjs";
import {INBOUND_URL,STATUS_URL} from "./webhook-candidate.mjs";
import {loadTwilioProfile} from "./twilio-profile-candidate.mjs";
import {createOperationalProvider} from "./operational-provider-candidate.mjs";
export const NATIVE_SMS_RUNTIME_UNLOCKED=false;
const urls=Object.freeze({inbound:INBOUND_URL,receipts:STATUS_URL,ack:"https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-ack-worker",campaign:"https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-sms"});
const reply=status=>new Response(null,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
export function fixedRuntimeRoute(req,external){
 try{const u=new URL(req.url),p=new URL(external).pathname;if(!["http:","https:"].includes(u.protocol)||u.username||u.password||u.search||u.hash||![p,p.replace("/functions/v1","")].includes(u.pathname))return null;return req.url===external?req:new Request(external,req);}catch{return null;}
}
export function packagedNativeRuntime({lane,read,request,mode="hosted-review"}){
 if(!Object.hasOwn(urls,lane))throw Error("SMS runtime locked");
 let rpc;
 return async req=>{
  if(mode!=="isolated-acceptance"&&(mode!=="hosted-review"||!NATIVE_SMS_RUNTIME_UNLOCKED))return reply(503);
  const fixed=fixedRuntimeRoute(req,urls[lane]);if(!fixed)return reply(403);
  try{
   // Auth login is lazy: malformed/unsigned requests never mint a token.
   rpc??=createNativeMachineRpc({mode,lane,read,request});
   if(lane==="inbound"||lane==="receipts"){let twilio;try{twilio=loadTwilioProfile(read);}catch{if(mode==="hosted-review")console.warn("HAG_SMS_WEBHOOK_CONFIGURATION");return reply(503);}return await fixedWebhook({lane,rpc,twilio})(fixed);}
   let provider;try{provider=createOperationalProvider({mode,read,transport:request});}catch{if(mode==="hosted-review")console.warn("HAG_SMS_OUTBOUND_CONFIGURATION");return reply(503);}
   return await fixedWorker({lane,rpc,provider})(fixed);
  }catch{return reply(503);}
 };
}
