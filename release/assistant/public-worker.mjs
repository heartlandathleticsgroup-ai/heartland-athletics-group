// Independent public release candidate. Only structured topic IDs cross the network.
import {validTopics,validPublicPlan} from "../../assets/js/assistant-public-topics.mjs";
import {compositionRequest,cloudflareComposer} from "./composition-core.mjs";
import {verifyChallengeDetailed} from "./public-admission.mjs";
import {createEdgeAdmission,AssistantAdmission} from "./admission-store.mjs";
import {verifyAcceptanceTicket,challengeDigest,ACCEPT_UNTIL} from "./acceptance-ticket.mjs";
export {AssistantAdmission};
const origins=new Set(["https://www.heartlandathleticsgroup.com","https://heartlandathleticsgroup.com"]);
const gates=["HAG_PUBLIC_ENABLED","HAG_PUBLIC_FREE_PLAN_VERIFIED","HAG_PUBLIC_PRIVACY_APPROVED","HAG_PUBLIC_ACCURACY_ACCEPTED","HAG_PUBLIC_EDGE_VERIFIED","HAG_PUBLIC_ROTATION_ACCEPTED","HAG_PUBLIC_ABUSE_ACCEPTED"];
const headers=o=>({"Cache-Control":"no-store","X-Content-Type-Options":"nosniff","Vary":"Origin",...(origins.has(o)?{"Access-Control-Allow-Origin":o,"Access-Control-Allow-Methods":"POST, OPTIONS","Access-Control-Allow-Headers":"content-type"}:{})});
const reply=(o,status,value)=>Response.json(value,{status,headers:headers(o)});
async function bounded(req){
 const reader=req.body?.getReader();if(!reader)throw Error("body");
 const chunks=[];let length=0;try{for(;;){const {done,value}=await reader.read();if(done)break;length+=value.byteLength;if(length>3072)throw Error("size");chunks.push(value)}}finally{await reader.cancel().catch(()=>{})}
 const bytes=new Uint8Array(length);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.length}
 return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
}
const enabled=env=>typeof env.HAG_PUBLIC_UNTIL==="string"&&Number.isFinite(Date.parse(env.HAG_PUBLIC_UNTIL))&&Date.now()<Date.parse(env.HAG_PUBLIC_UNTIL)&&gates.every(k=>env[k]==="true")&&typeof env.HAG_PUBLIC_TURNSTILE_SECRET==="string"&&env.HAG_PUBLIC_TURNSTILE_SECRET.length>=20&&typeof env.HAG_PUBLIC_HMAC_SECRET==="string"&&env.HAG_PUBLIC_HMAC_SECRET.length>=40&&env.HAG_PUBLIC_TURNSTILE_SECRET!==env.HAG_PUBLIC_HMAC_SECRET&&!!env.AI&&!!env.ADMISSION&&!!env.BUDGET;
export function createPublicHandler({request=(url,options)=>globalThis.fetch(url,options),admissionFactory=createEdgeAdmission,composerFactory=cloudflareComposer}={}){
 return async(req,env)=>{
  const o=req.headers.get("origin")||"";
  const path=new URL(req.url).pathname;
  if(!["/public/compose","/public/status","/acceptance/compose"].includes(path))return reply(o,404,{ok:false});
  if(!origins.has(o))return reply(o,403,{ok:false});
  if(path==="/public/status")return req.method==="GET"&&!req.headers.has("authorization")&&!req.headers.has("cookie")?reply(o,200,{ok:true,configured:enabled(env)}):reply(o,405,{ok:false});
  const acceptance=path==="/acceptance/compose";
  const acceptanceEnabled=env.HAG_PUBLIC_ACCEPTANCE_ENABLED==="true"&&env.HAG_PUBLIC_ENABLED==="false"&&Date.now()<ACCEPT_UNTIL&&typeof env.HAG_PUBLIC_ACCEPTANCE_SECRET==="string"&&env.HAG_PUBLIC_ACCEPTANCE_SECRET.length>=40&&typeof env.HAG_PUBLIC_HMAC_SECRET==="string"&&env.HAG_PUBLIC_HMAC_SECRET.length>=40&&typeof env.HAG_PUBLIC_TURNSTILE_SECRET==="string"&&env.HAG_PUBLIC_TURNSTILE_SECRET.length>=20&&!!env.AI&&!!env.ADMISSION&&!!env.BUDGET;
  if(acceptance?!acceptanceEnabled:!enabled(env))return reply(o,503,{ok:false,code:"public_locked"});
  if(req.method==="OPTIONS")return new Response(null,{status:204,headers:headers(o)});
  if(req.method!=="POST")return reply(o,405,{ok:false});
  if(req.headers.has("authorization")||req.headers.has("cookie")||req.headers.get("content-type")!=="application/json")return reply(o,400,{ok:false});
  try{
   const b=await bounded(req);
   if(!b||Array.isArray(b)||typeof b!=="object")return reply(o,400,{ok:false});
   const keys=Object.keys(b).sort().join(",");
   const legacy=keys==="challenge,consent,optional,primary"&&b.consent===true;
   const information=keys==="challenge,optional,primary,request"&&b.request==="website-information-v1";
   const ownerTest=keys==="challenge,consent,optional,primary,ticket"&&b.consent===true;
   if(acceptance?!ownerTest:!(legacy||information))return reply(o,400,{ok:false});
   if(information&&env.HAG_PUBLIC_NOTICE_MODE!=="true")return reply(o,503,{ok:false,code:"public_locked"});
   if(!validTopics(b.primary,b.optional)||typeof b.challenge!=="string"||!b.challenge||b.challenge.length>2048)return reply(o,400,{ok:false});
   const tokenDigest=await challengeDigest(b.challenge);
   if(acceptance&&!await verifyAcceptanceTicket({ticket:b.ticket,digest:tokenDigest,primary:b.primary,optional:b.optional,secret:env.HAG_PUBLIC_ACCEPTANCE_SECRET}))return reply(o,403,{ok:false,code:"ticket_denied"});
   const challenge=await verifyChallengeDetailed({token:b.challenge,secret:env.HAG_PUBLIC_TURNSTILE_SECRET,origin:o,request});
   if(!challenge.ok)return reply(o,403,{ok:false,code:"challenge_failed",...(acceptance?{reason:challenge.reason}:{})});
   const admit=admissionFactory({binding:env.ADMISSION,hmacSecret:env.HAG_PUBLIC_HMAC_SECRET,directEdgeVerified:true});
   if(await admit({request:req,tokenDigest})!==true)return reply(o,429,{ok:false,code:"rate_limited"});
   // Share the existing atomic budget and durable emergency stop with the private pilot.
   const stub=env.BUDGET.get(env.BUDGET.idFromName("hag-assistant-global"));
   const reserved=await stub.fetch("https://budget.internal/reserve",{method:"POST"});
   if(!reserved.ok||(await reserved.json()).ok!==true)return reply(o,429,{ok:false,code:"budget_locked"});
   const modelRequest=compositionRequest("",b.primary,b.optional);
   modelRequest.messages[1]={role:"user",content:JSON.stringify({primary:b.primary,requestedTopics:b.optional})};
   let plan=await composerFactory(env.AI)(modelRequest);
   if(typeof plan==="string"){if(plan.length>512)throw Error("plan");plan=JSON.parse(plan)}
   if(!validPublicPlan(plan,b))return reply(o,503,{ok:false,code:"guide_fallback"});
   return reply(o,200,{ok:true,plan});
  }catch{return reply(o,503,{ok:false,code:"guide_fallback"})}
 };
}
export default {fetch:createPublicHandler()};
