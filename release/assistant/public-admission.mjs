// Unmounted release candidate. Never import into the live pilot until all gates pass.
import {KNOWLEDGE} from "../../assets/js/assistant-knowledge.mjs";
import {composeReviewedAnswer} from "./composition-core.mjs";
import {answerQuestion} from "../../assets/js/assistant-engine.mjs";
const HOSTS=new Set(["heartlandathleticsgroup.com","www.heartlandathleticsgroup.com"]);
const TOPICS=new Set(KNOWLEDGE.map(x=>x.id));
const ORIGINS=new Set([...HOSTS].map(h=>"https://"+h));
const GATES=["publicEnabled","freePlanVerified","credentialRotated","privacyApproved","accuracyAccepted"];
const json=(value,status,origin)=>Response.json(value,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff","Vary":"Origin",...(ORIGINS.has(origin)?{"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"content-type","Access-Control-Allow-Methods":"POST,OPTIONS"}:{})}});
async function readBody(req){
 const reader=req.body?.getReader();if(!reader)throw Error("body");
 const chunks=[];let size=0;
 try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>4096)throw Error("body size");chunks.push(value)}}finally{await reader.cancel().catch(()=>{})}
 const bytes=new Uint8Array(size);let off=0;for(const chunk of chunks){bytes.set(chunk,off);off+=chunk.length}
 return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
}
// Finite diagnostic reasons; never return provider payloads, hostnames, tokens, or secrets.
export async function verifyChallengeDetailed({token,secret,origin,request=(url,options)=>globalThis.fetch(url,options),now=Date.now()}){
 if(typeof token!=="string"||!token||token.length>2048||typeof secret!=="string"||!secret||!ORIGINS.has(origin))return {ok:false,reason:"invalid-validation-input"};
 try{
  const r=await request("https://challenges.cloudflare.com/turnstile/v0/siteverify",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({secret,response:token}),redirect:"manual",signal:AbortSignal.timeout(8000)});
  // Workers compatibility dates before 2026-12-22 reject redirect:error. Manual never follows; reject all non-2xx and redirects.
  if(r.redirected||r.status>=300&&r.status<400||!r.ok)return {ok:false,reason:"siteverify-http-error"};
  const v=await r.json();
  if(v?.success!==true){
   const allowed=["missing-input-secret","invalid-input-secret","missing-input-response","invalid-input-response","bad-request","timeout-or-duplicate","internal-error"];
   const errors=Array.isArray(v?.["error-codes"])?v["error-codes"]:[];
   return {ok:false,reason:allowed.find(x=>errors.includes(x))||"siteverify-rejected"};
  }
  if(v.hostname!==new URL(origin).hostname)return {ok:false,reason:"hostname-mismatch"};
  if(v.action!=="hag_assistant")return {ok:false,reason:"action-mismatch"};
  const issued=Date.parse(v.challenge_ts);
  if(!Number.isFinite(issued))return {ok:false,reason:"invalid-challenge-timestamp"};
  if(issued>now+5000)return {ok:false,reason:"future-challenge-timestamp"};
  if(issued<now-300000)return {ok:false,reason:"expired-challenge-timestamp"};
  return {ok:true};
 }catch{return {ok:false,reason:"siteverify-unavailable"}}
}
export async function verifyChallenge(options){return (await verifyChallengeDetailed(options)).ok;}
// admit MUST atomically reject a used token digest and enforce a trusted edge client limit.
// reserve MUST atomically enforce the existing global daily/minute budget and durable stop.
// Neither adapter is mounted or provisioned here; no production launch is possible from this file alone.
export function createPublicAssistant({gates={},secret,admit,reserve,model,loadFacts,request=(url,options)=>globalThis.fetch(url,options)}={}){
 return async req=>{
  const origin=req.headers.get("origin")||"";
  if(!ORIGINS.has(origin))return json({ok:false},403,origin);
  if(!GATES.every(k=>gates[k]===true)||!secret||![admit,reserve,model,loadFacts].every(x=>typeof x==="function"))return json({ok:false,code:"public_locked"},503,origin);
  if(req.method==="OPTIONS")return new Response(null,{status:204,headers:json({},200,origin).headers});
  if(req.method!=="POST")return json({ok:false},405,origin);
  if(req.headers.get("authorization")||req.headers.get("content-type")!=="application/json")return json({ok:false},400,origin);
  try{
   const b=await readBody(req);
   if(!b||typeof b!=="object"||Array.isArray(b)||Object.keys(b).some(k=>!["question","previousTopic","consent","challenge"].includes(k))||b.consent!==true||typeof b.question!=="string"||!b.question.trim()||b.question.length>400||typeof b.challenge!=="string"||!b.challenge||b.challenge.length>2048||!(b.previousTopic==null||TOPICS.has(b.previousTopic)))return json({ok:false},400,origin);
   const local=answerQuestion(b.question,b.previousTopic);
   if(local.id==="private"||local.id==="unknown")return json({ok:false,code:"use_local_guide"},422,origin);
   if(!await verifyChallenge({token:b.challenge,secret,origin,request}))return json({ok:false,code:"challenge_failed"},403,origin);
   const hash=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(b.challenge));
   const digest=Array.from(new Uint8Array(hash),v=>v.toString(16).padStart(2,"0")).join("");
   if(await admit({request:req,tokenDigest:digest})!==true)return json({ok:false,code:"rate_limited"},429,origin);
   // Do not transmit the visitor's question to the inference provider. Only the reviewed catalog,
   // mandatory topic, and locally inferred optional topic choices are sent for composition.
   const safeModel=async plan=>{
    const catalog=JSON.parse(plan.messages[0].content.split("Approved records: ").at(-1));
    return model({...plan,messages:[plan.messages[0],{role:"user",content:JSON.stringify({primary:catalog[0].id,requestedTopics:catalog.slice(1).map(x=>x.id)})}]});
   };
   const result=await composeReviewedAnswer({question:b.question,previousTopic:b.previousTopic,model:safeModel,reserve:async()=>await reserve()===true,loadFacts});
   return json({ok:true,result},200,origin);
  }catch{return json({ok:false,code:"unavailable"},503,origin)}
 };
}
