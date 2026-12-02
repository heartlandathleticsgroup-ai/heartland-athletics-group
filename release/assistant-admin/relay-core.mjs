import {TEST_CASES} from "../../admin/assistant-cases.mjs";
export const ORIGINS=Object.freeze(["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"]);
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co";
const WORKER="https://hag-assistant-pilot.heartlandathleticsgroup.workers.dev";
const json=(body,status,origin)=>Response.json(body,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff","Vary":"Origin",...(ORIGINS.includes(origin)?{"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"authorization,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS"}:{})}});
async function bounded(req){
 const reader=req.body?.getReader();if(!reader)throw Error("body");
 let length=0,parts=[];try{for(;;){const {value,done}=await reader.read();if(done)break;length+=value.length;if(length>512)throw Error("size");parts.push(value)}}finally{await reader.cancel().catch(()=>{})}
 const bytes=new Uint8Array(length);let offset=0;for(const part of parts){bytes.set(part,offset);offset+=part.length}
 return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
}
export function createRelay({enabled=false,freePlanVerified=false,publishableKey,pilotSecret,request=globalThis.fetch}={}){
 return async req=>{
  const origin=req.headers.get("origin")||"";
  if(!ORIGINS.includes(origin))return json({ok:false},403,origin);
  if(req.method==="OPTIONS")return new Response(null,{status:204,headers:json({},200,origin).headers});
  if(req.method!=="POST")return json({ok:false},405,origin);
  // Disabled source configuration remains fail-closed. No calls or secret reads while locked.
  if(!enabled||!freePlanVerified||typeof pilotSecret!=="string"||pilotSecret.length<40||typeof publishableKey!=="string"||!publishableKey)return json({ok:false,code:"pilot_locked"},503,origin);
  const bearer=req.headers.get("authorization");
  if(!bearer||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(bearer)||bearer.length>8192)return json({ok:false},403,origin);
  if(req.headers.get("content-type")!=="application/json")return json({ok:false},400,origin);
  try{
   const b=await bounded(req),action=b?.action,keys=Object.keys(b||{});
   if(!b||Array.isArray(b)||typeof b!=="object"||!["status","stop","test","public-ticket"].includes(action))return json({ok:false},400,origin);
   const test=(action==="test"||action==="public-ticket")?TEST_CASES.find(x=>x.id===b.caseId):null;
   if(action==="status"&&keys.length!==1||action==="stop"&&(keys.length!==2||b.confirm!==true)||action==="test"&&(keys.length!==2||!test))return json({ok:false},400,origin);
   if(action==="public-ticket"&&(keys.length!==3||!test?.topics?.length||typeof b.digest!=="string"||!/^[a-f0-9]{64}$/.test(b.digest)))return json({ok:false},400,origin);
   const auth=await request(BASE+"/rest/v1/rpc/hag_admin_access_state",{method:"POST",headers:{apikey:publishableKey,authorization:bearer,"content-type":"application/json"},body:"{}",redirect:"error",signal:AbortSignal.timeout(5000)});
   if(!auth.ok||await auth.json()!=="authorized")return json({ok:false},403,origin);
   // Administrator JWT is sent only to existing Supabase auth check, never to Cloudflare.
   const path=action==="test"?"ask":action;
   const payload=action==="test"?{question:test.question}:action==="stop"?{confirm:true}:action==="public-ticket"?{caseId:test.id,digest:b.digest}:{};
   const response=await request(WORKER+"/pilot/"+path,{method:"POST",headers:{authorization:"Bearer "+pilotSecret,"content-type":"application/json"},body:JSON.stringify(payload),redirect:"error",signal:AbortSignal.timeout(15000)});
   if(!response.ok)return json({ok:false,code:"pilot_unavailable"},503,origin);
   const result=await response.json();
   if(result?.ok!==true)return json({ok:false,code:"pilot_unavailable"},503,origin);
   if(action==="public-ticket"){if(typeof result.ticket!=="string"||result.ticket.length>256||!/^[a-z0-9.-]+$/.test(result.ticket))return json({ok:false},503,origin);return json({ok:true,ticket:result.ticket},200,origin);}
   if(action==="test"){
    const v=result.result;
    if(typeof v?.id!=="string"||typeof v.answer!=="string"||v.answer.length>3000||!["guide","model-selected","model-composed"].includes(v.mode))return json({ok:false},503,origin);
    const required=test.topics||[];
    const composed=v.mode==="model-composed"&&Array.isArray(v.topics)&&v.topics.length<=3&&v.topics[0]===v.id&&v.topics.every(x=>typeof x==="string"&&(x===test.expected||required.includes(x)));
    const passed=v.id===test.expected&&(!required.length||composed&&required.every(id=>v.topics.includes(id)));
    return json({ok:true,caseId:test.id,expected:test.expected,actual:v.id,passed,mode:v.mode,answer:v.answer,modelEvidence:v.mode==="model-selected"||composed,compositionRequired:required.length>0},200,origin);
   }
   if(typeof result.stopped!=="boolean"||typeof result.enabled!=="boolean"||typeof result.freePlanVerified!=="boolean"||result.publicLaunch!==false||![result.dayUsed,result.minuteUsed,result.dayCap,result.minuteCap].every(n=>Number.isSafeInteger(n)&&n>=0)||result.dayCap!==100||result.minuteCap!==5||result.dayUsed>result.dayCap||result.minuteUsed>result.minuteCap||typeof result.model!=="string")return json({ok:false},503,origin);
   return json({ok:true,enabled:result.enabled,freePlanVerified:result.freePlanVerified,stopped:result.stopped,dayUsed:result.dayUsed,minuteUsed:result.minuteUsed,dayCap:result.dayCap,minuteCap:result.minuteCap,model:result.model,compositionAvailable:result.compositionAvailable===true&&result.syntheticCaseCount===10,syntheticCaseCount:result.compositionAvailable===true&&result.syntheticCaseCount===10?10:7,pilotExpiresAt:typeof result.pilotExpiresAt==="string"&&Number.isFinite(Date.parse(result.pilotExpiresAt))?new Date(result.pilotExpiresAt).toISOString():null,publicLaunch:false},200,origin);
  }catch{return json({ok:false,code:"pilot_unavailable"},503,origin)}
 };
}
