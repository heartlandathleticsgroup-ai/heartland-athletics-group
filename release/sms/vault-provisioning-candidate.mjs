// Temporary, owner-authorized, fixed endpoint. No service role, DB login or provider request.
import {deriveLaneKey} from "./fixed-rpc-client-candidate.mjs";
export const VAULT_PROVISIONING_UNLOCKED=false;
export const VAULT_CANARY_UNLOCKED=false;
const canaryId=id=>/^cafe000[01]-/.test(id);
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co";
export const PROVISION_URL=BASE+"/functions/v1/hag-sms-vault-provision";
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const origins=["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"];
const route="/hag-sms-vault-provision";
const corsHeaders=["authorization","apikey","content-type"];
// Gateway routing owns the inbound authority. The runtime URL can be rewritten.
// Match only the two exact function paths, never a suffix or forwarded header.
// Outbound RPC destinations remain fixed to BASE, independent of inbound URL.
function fixedRoute(raw){
 try{const u=new URL(raw);return ["http:","https:"].includes(u.protocol)&&!u.username&&!u.password&&!u.search&&!u.hash&&(u.pathname===route||u.pathname==="/functions/v1"+route);}
 catch{return false;}
}
function preflight(req,origin){
 const method=req.headers.get("access-control-request-method");
 const requested=(req.headers.get("access-control-request-headers")||"").split(",").map(x=>x.trim().toLowerCase());
 if(method!=="POST"||requested.some(x=>!corsHeaders.includes(x))||new Set(requested).size!==requested.length)return response(403,origin);
 return new Response(null,{status:204,headers:{"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Methods":"POST","Access-Control-Allow-Headers":corsHeaders.join(","),"Access-Control-Max-Age":"0","Cache-Control":"no-store","Vary":"Origin, Access-Control-Request-Method, Access-Control-Request-Headers"}});
}
function response(status,origin,passed=false){
 const headers={"Content-Type":"application/json","Cache-Control":"no-store","X-Content-Type-Options":"nosniff","Vary":"Origin"};
 if(origins.includes(origin))headers["Access-Control-Allow-Origin"]=origin;
 return new Response(JSON.stringify({passed}),{status,headers});
}
async function boundedBody(stream,max,signal){
 if(!stream)throw Error("body");const reader=stream.getReader();const parts=[];let size=0;
 let abort;const stop=new Promise((_,reject)=>{abort=()=>reject(Error("deadline"));signal.addEventListener("abort",abort,{once:true});});
 try{
  if(signal.aborted)throw Error("deadline");
  for(;;){const {done,value}=await Promise.race([reader.read(),stop]);if(done)break;size+=value.byteLength;if(size>max)throw Error("size");parts.push(value);}
  const bytes=new Uint8Array(size);let at=0;for(const p of parts){bytes.set(p,at);at+=p.byteLength;}
  return new TextDecoder("utf-8",{fatal:true}).decode(bytes);
 }finally{signal.removeEventListener("abort",abort);void reader.cancel().catch(()=>{});}
}
export function createVaultProvisioning({mode,read,request}){
 const canary=mode==="isolated-canary"||mode==="hosted-canary";
 const isolated=mode==="isolated"||mode==="isolated-canary";
 if(!(isolated||(mode==="hosted-canary"&&VAULT_CANARY_UNLOCKED)||(mode==="hosted-review"&&VAULT_PROVISIONING_UNLOCKED))||typeof read!=="function"||typeof request!=="function"||(isolated&&request===globalThis.fetch))return async()=>response(503,null);
 return async req=>{
  const origin=req.headers.get("origin");
  if(!fixedRoute(req.url)||!origins.includes(origin))return response(403,origin);
  // OPTIONS is transport negotiation only; no bearer, secret reads, body or RPC.
  if(req.method==="OPTIONS")return preflight(req,origin);
  const bearer=req.headers.get("authorization");
  if(req.method!=="POST"||!bearer||bearer.length>8192||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(bearer)||req.headers.has("content-encoding")||!/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(req.headers.get("content-type")||""))return response(403,origin);
  const c=new AbortController();let timer,abort;
  const deadline=new Promise((_,reject)=>{abort=()=>reject(Error("deadline"));timer=setTimeout(()=>{c.abort();abort();},5000);});
  const run=async()=>{
   const raw=await boundedBody(req.body,128,c.signal);
   // Exact shape, no duplicate keys, arbitrary values or caller-supplied secret material.
   const m=/^\s*\{\s*"authorizationId"\s*:\s*"([a-f0-9-]{36})"\s*\}\s*$/.exec(raw);
   if(!m||!uuid.test(m[1])||canaryId(m[1])!==canary)return response(403,origin);
   const p_id=m[1],pub=read("HAG_PROJECT_PUBLISHABLE_KEY");
   if(!/^sb_publishable_[A-Za-z0-9_-]+$/.test(pub||""))return response(503,origin);
   const rpc=async(name,body)=>{
    if(c.signal.aborted)throw Error("deadline");
    const res=await request(BASE+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:pub,Authorization:bearer,"Content-Type":"application/json"},body:JSON.stringify(body),signal:c.signal,redirect:"error",cache:"no-store",credentials:"omit"});
    if(res.status!==200||res.redirected)throw Error("unavailable");
    return (await boundedBody(res.body,16,c.signal)).trim()==="true";
   };
   if(!await rpc("hag_sms_vault_provision_ready",{p_id}))return response(403,origin);
   if(c.signal.aborted)return response(503,origin);
   // Canary inputs are public ticket-derived fixtures, never runtime provider secrets.
   const fixture=p_id.replaceAll("-","");
   const token=canary?fixture:read("HAG_SMS_TWILIO_AUTH_TOKEN"),key=canary?fixture.split("").reverse().join(""):read("HAG_SMS_TWILIO_API_KEY_SECRET");
   const args={p_id,p_inbound:deriveLaneKey("inbound",token).toString("hex"),p_receipts:deriveLaneKey("receipts",token).toString("hex"),p_ack:deriveLaneKey("ack",key).toString("hex"),p_campaign:deriveLaneKey("campaign",key).toString("hex")};
   // No retries, request or exception logging. Only fixed boolean result is returned.
   const ok=await rpc("hag_sms_vault_provision_commit",args);
   return response(ok?200:409,origin,ok);
  };
  try{return await Promise.race([run(),deadline]);}catch{return response(503,origin);}finally{clearTimeout(timer);c.abort();}
 };
}
