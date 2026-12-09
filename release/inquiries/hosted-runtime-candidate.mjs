// Deployable composition with independent source lock. No env access while locked.
import {INQUIRY_HOSTED_RUNTIME_ENABLED} from "./release-flags.mjs";
import {createInquiryTransport} from "./transport-candidate.mjs";
import {createInquiryNotificationWorker} from "./notification-worker-candidate.mjs";
import {createHostedRestrictedInquiryExecutor} from "./restricted-executor-candidate.mjs";
import {createCredentialVault} from "../gmail/runtime/backend.mjs";
const locked=()=>new Response(null,{status:503,headers:{"Cache-Control":"no-store"}});
export function createHostedInquiryRuntime({kind,postgres,read,fetcher}={}){
 if(!INQUIRY_HOSTED_RUNTIME_ENABLED)return locked;
 try{
  if(typeof read!=="function"||typeof fetcher!=="function"||typeof postgres!=="function")return locked;
  const required=n=>{const v=read(n);if(typeof v!=="string"||!v.length)throw Error("Configuration unavailable");return v;};
  const db=k=>createHostedRestrictedInquiryExecutor({kind:k,postgres,url:required("HAG_INQUIRY_"+k.toUpperCase()+"_DATABASE_URL"),ca:required("HAG_DATABASE_CA_PEM")});
  const request=(url,init)=>fetcher(url,init);
  if(kind==="ingress")return createInquiryTransport({mode:"hosted-review",endpoint:"edge",secret:required("HAG_INQUIRY_TURNSTILE_SECRET"),request,execute:db("ingress")});
  if(kind!=="worker")return locked;
  const vault=createCredentialVault({key:required("HAG_GMAIL_VAULT_KEY"),version:required("HAG_GMAIL_VAULT_KEY_VERSION")});
  const run=createInquiryNotificationWorker({mode:"hosted-review",execute:db("worker"),brokerExecute:db("broker"),vaultFor:v=>v===vault.version?vault:null,request,clientId:required("HAG_GMAIL_CLIENT_ID"),clientSecret:required("HAG_GMAIL_CLIENT_SECRET")});
  return async req=>{
   if(req.url!=="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiry-worker"||req.method!=="POST"||req.headers.has("origin")||req.headers.get("content-type")!=="application/json")return new Response(null,{status:403});
   const reader=req.body?.getReader();if(!reader)return new Response(null,{status:400});
   let raw="",timer;try{
    const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Deadline")),1000);});
    for(;;){const {value,done}=await Promise.race([reader.read(),timeout]);if(done)break;if(value.byteLength>2||raw.length+value.byteLength>2)return new Response(null,{status:400});raw+=new TextDecoder("utf-8",{fatal:true}).decode(value);}
   }catch{return new Response(null,{status:400});}finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
   if(raw!=="{}")return new Response(null,{status:400});
   // Worker only claims when DB issued a single-use wake. No public body controls the send.
   const r=await run();return new Response(null,{status:r.state==="held"||r.state==="locked"?503:204,headers:{"Cache-Control":"no-store"}});
  };
 }catch{return locked;}
}
