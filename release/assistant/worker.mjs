import {cloudflareModel,resolvePilot,reserveQuota} from "./model-core.mjs";
import {loadAssistantFacts} from "../../assets/js/assistant-cms.mjs";
const json=(body,status=200)=>Response.json(body,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
const digest=async v=>new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(v)));
async function sameSecret(received,expected){
 if(typeof expected!=="string"||expected.length<40||typeof received!=="string"||received.length>256)return false;
 const a=await digest(received),b=await digest(expected);let diff=0;for(let i=0;i<a.length;i++)diff|=a[i]^b[i];return diff===0;
}
async function readBounded(req){
 const reader=req.body?.getReader();if(!reader)throw Error("body");
 let bytes=0,parts=[];try{for(;;){const {value,done}=await reader.read();if(done)break;bytes+=value.length;if(bytes>2048)throw Error("size");parts.push(value)}}finally{await reader.cancel().catch(()=>{})}
 const out=new Uint8Array(bytes);let offset=0;for(const part of parts){out.set(part,offset);offset+=part.length}
 return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(out));
}
export class AssistantBudget{
 constructor(ctx){this.ctx=ctx;ctx.storage.sql.exec("create table if not exists quota(singleton integer primary key check(singleton=1),date text not null,day integer not null,minute integer not null,count integer not null)");}
 async fetch(req){if(req.method!=="POST"||new URL(req.url).pathname!=="/reserve")return json({ok:false},404);return json({ok:reserveQuota(this.ctx.storage)});}
}
export default {async fetch(req,env){
 // Owner-only synthetic pilot; no public CORS and no browser API key.
 if(new URL(req.url).pathname!=="/pilot/ask"||req.method!=="POST")return json({ok:false},404);
 if(env.HAG_AI_ENABLED!=="true"||env.HAG_AI_FREE_PLAN_VERIFIED!=="true")return json({ok:false},503);
 if(!await sameSecret(req.headers.get("authorization"),"Bearer "+(env.HAG_AI_PILOT_SECRET||""))||!env.HAG_AI_PILOT_SECRET||env.HAG_AI_PILOT_SECRET.length<40)return json({ok:false},403);
 if(req.headers.get("origin")||req.headers.get("content-type")!=="application/json")return json({ok:false},400);
 try{
  const body=await readBounded(req);
  if(!body||typeof body!=="object"||Array.isArray(body)||Object.keys(body).some(k=>!["question","previousTopic"].includes(k))||typeof body.question!=="string"||!body.question.trim()||body.question.length>400||!(body.previousTopic==null||typeof body.previousTopic==="string"&&body.previousTopic.length<=40))return json({ok:false},400);
  const reserve=async()=>{const stub=env.BUDGET.get(env.BUDGET.idFromName("hag-assistant-global"));const r=await stub.fetch("https://budget.internal/reserve",{method:"POST"});return r.ok&&(await r.json()).ok===true;};
  const result=await resolvePilot({question:body.question,previousTopic:body.previousTopic,model:cloudflareModel(env.AI),reserve,loadFacts:loadAssistantFacts});
  return json({ok:true,result});
 }catch{return json({ok:false},503)}
}};
