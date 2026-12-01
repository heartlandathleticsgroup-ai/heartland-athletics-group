// Entry point for a future isolated deployment package. No hosted mutation.
// Importing this file does not enable authorization or email.
import postgres from "npm:postgres@3.4.9";
import {createReleaseRuntime} from "./runtime/runtime.mjs";
const read=name=>Deno.env.get(name);
const key=(name)=>({key:read(name),version:read(name+"_VERSION")});
const optionalKey=name=>read(name)||read(name+"_VERSION")?key(name):null;
// Disabled deployment preparation: a source-level lock prevents accidental activation
// even if a previously configured environment flag is true. A later reviewed release
// must explicitly change this constant; merely adding private secrets cannot open it.
export const RELEASE_RUNTIME_UNLOCKED=false;
let runtime;
function getRuntime(kind){
 if(runtime)return runtime;
 const runtimeState=RELEASE_RUNTIME_UNLOCKED?read("HAG_GMAIL_RUNTIME_STATE"):"disabled";
 const config=runtimeState!=="approved-runtime"?{runtime:"disabled"}:{
  runtime:runtimeState,oauth:read("HAG_GMAIL_OAUTH_ENABLED")==="true",send:read("HAG_GMAIL_SEND_ENABLED")==="true",preferences:read("HAG_PREFERENCES_ENABLED")==="true",sportPreferences:read("HAG_SPORT_PREFERENCES_ENABLED")==="true",
  controlDb:read("HAG_GMAIL_CONTROL_DATABASE_URL"),dispatchDb:read("HAG_GMAIL_DISPATCH_DATABASE_URL"),gatewayDb:read("HAG_SUBSCRIPTION_DATABASE_URL"),ca:read("HAG_DATABASE_CA_PEM"),
  clientId:read("HAG_GMAIL_CLIENT_ID"),clientSecret:read("HAG_GMAIL_CLIENT_SECRET"),postalFooter:read("HAG_PRIVATE_POSTAL_FOOTER"),
  publishableKey:read("HAG_PROJECT_PUBLISHABLE_KEY"),workerKey:read("HAG_GMAIL_WORKER_KEY"),vault:key("HAG_GMAIL_VAULT_KEY"),nextVault:optionalKey("HAG_GMAIL_NEXT_VAULT_KEY"),outbox:key("HAG_EMAIL_OUTBOX_KEY"),priorOutbox:optionalKey("HAG_EMAIL_PRIOR_OUTBOX_KEY")
 };
 // Only the future reviewed preference entrypoint may construct SMS intake.
 // All existing source-level locks still apply; no new secret names.
 if(kind==="preferences"&&runtimeState==="approved-runtime"&&config.preferences&&config.sportPreferences&&read("HAG_SMS_ENROLLMENT_ENABLED")==="true"){
  config.smsIntake={enabled:true,mode:"release-candidate",databaseUrl:read("HAG_SMS_INTAKE_DATABASE_URL"),number:read("HAG_SMS_NUMBER"),joinKey:read("HAG_SMS_JOIN_KEY")};
 }
 runtime=createReleaseRuntime({config,postgres,fetcher:globalThis.fetch.bind(globalThis)});
 return runtime;
}
// Supabase's internal router may strip /functions/v1 from the request path.
const names={control:"hag-gmail-control",worker:"hag-gmail-worker",preferences:"hag-subscriptions"};
export function canonicalEdgeRequest(req,kind){
 const name=names[kind];if(!name)throw Error("Invalid entrypoint");
 const url=new URL(req.url),p=url.pathname,short="/"+name,long="/functions/v1/"+name;
 const path=p===short||p.startsWith(short+"/")?"/functions/v1"+p:p===long||p.startsWith(long+"/")?p:null;
 if(!path)throw Error("Unexpected function route");
 const init={method:req.method,headers:req.headers};if(req.body&&req.method!=="GET"&&req.method!=="HEAD"){init.body=req.body;init.duplex="half";}
 return new Request("https://unrqbfngcgvqnytxbtgj.supabase.co"+path+url.search,init);
}
export function handler(kind){
 if(!["control","worker","preferences"].includes(kind))throw Error("Invalid runtime entrypoint");
 return async req=>{
  try{return await getRuntime(kind)[kind](canonicalEdgeRequest(req,kind));}
  catch{return new Response('{"ok":false}',{status:503,headers:{"Content-Type":"application/json","Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});}
 };
}
