// Scoped email-only activation package, not the Gmail connection/control entry.
// Existing global HAG_* release flags stay false for the connection-only
// handler; this entry is deployed to the two email endpoints only.
// Initial approved usage lease (UTC), based on December 1 Free-plan evidence.
// Expiration blocks new enrollment, link issuance and provider sends, but
// preserves existing standard unsubscribe and preference redemption.
import {createReleaseRuntime} from "./runtime/runtime.mjs";
export const EMAIL_USAGE_UNTIL="2026-12-08T17:00:00Z";
export const deliveryWindow=(now=Date.now())=>Number.isFinite(now)&&now<Date.parse(EMAIL_USAGE_UNTIL);
const api="https://unrqbfngcgvqnytxbtgj.supabase.co";
const unavailable=()=>new Response('{"ok":false,"disabled":true}',{status:503,headers:{"Content-Type":"application/json","Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
export function emailReleaseConfig(read,now=Date.now){
 const key=n=>({key:read(n),version:read(n+"_VERSION")});
 const optional=n=>read(n)||read(n+"_VERSION")?key(n):null;
 if(["HAG_GMAIL_SEND_ENABLED","HAG_PREFERENCES_ENABLED","HAG_SPORT_PREFERENCES_ENABLED"].some(n=>read(n)!=="false")||read("HAG_GMAIL_RUNTIME_STATE")!=="approved-runtime"||read("HAG_GMAIL_OAUTH_ENABLED")!=="true")throw Error("Existing connection control configuration must be preserved");
 return {runtime:"approved-runtime",oauth:true,send:true,preferences:true,sportPreferences:true,deliveryWindow:()=>deliveryWindow(now()),controlDb:read("HAG_GMAIL_CONTROL_DATABASE_URL"),dispatchDb:read("HAG_GMAIL_DISPATCH_DATABASE_URL"),gatewayDb:read("HAG_SUBSCRIPTION_DATABASE_URL"),ca:read("HAG_DATABASE_CA_PEM"),clientId:read("HAG_GMAIL_CLIENT_ID"),clientSecret:read("HAG_GMAIL_CLIENT_SECRET"),postalFooter:read("HAG_PRIVATE_POSTAL_FOOTER"),publishableKey:read("HAG_PROJECT_PUBLISHABLE_KEY"),workerKey:read("HAG_GMAIL_WORKER_KEY"),vault:key("HAG_GMAIL_VAULT_KEY"),nextVault:optional("HAG_GMAIL_NEXT_VAULT_KEY"),outbox:key("HAG_EMAIL_OUTBOX_KEY"),priorOutbox:optional("HAG_EMAIL_PRIOR_OUTBOX_KEY")};
}
export function createEmailRelease({kind,postgres,read,fetcher,now=Date.now}){
 if(!["worker","preferences"].includes(kind))throw Error("Email-only endpoint required");
 const slug=kind==="worker"?"hag-gmail-worker":"hag-subscriptions",short="/"+slug,long="/functions/v1/"+slug;
 let runtime;
 return async req=>{
  try{
   const u=new URL(req.url),p=u.pathname,canonical=p===short||kind==="preferences"&&p===short+"/unsubscribe"?"/functions/v1"+p:p===long||kind==="preferences"&&p===long+"/unsubscribe"?p:null;
   if(!canonical||u.search)return unavailable();
   if(req.method==="GET"||kind==="worker"&&req.method==="POST"&&!["x-hag-timestamp","x-hag-nonce","x-hag-signature","x-hag-native-nonce","x-hag-native-proof"].some(n=>req.headers.has(n)))return unavailable();
   if(!runtime)runtime=createReleaseRuntime({config:{...emailReleaseConfig(read,now),nativeWake:kind==="worker",requireNativeScheduler:kind==="preferences"},postgres,fetcher,now});
   const init={method:req.method,headers:req.headers};if(req.body&&req.method!=="GET"&&req.method!=="HEAD"){init.body=req.body;init.duplex="half";}
   return await runtime[kind](new Request(api+canonical,init));
  }catch{return unavailable();}
 };
}
