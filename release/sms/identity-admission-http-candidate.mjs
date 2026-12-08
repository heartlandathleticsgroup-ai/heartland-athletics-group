// Isolated only. No environment reads, default fetch, or hosted unlock here.
export const HOSTED_IDENTITY_HTTP_UNLOCKED=false;
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co";
const ORIGINS=new Set(["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"]);
const bodyPattern=/^\s*\{\s*"ticket"\s*:\s*"([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})"\s*\}\s*$/;
function reply(status,origin,data={ok:false}){
 return new Response(JSON.stringify(data),{status,headers:{"content-type":"application/json","cache-control":"no-store","x-content-type-options":"nosniff","vary":"Origin",...(ORIGINS.has(origin)?{"access-control-allow-origin":origin,"access-control-allow-headers":"authorization,apikey,content-type","access-control-allow-methods":"POST,OPTIONS"}:{})}});
}
async function bounded(fn,ms){
 let timer;try{return await Promise.race([Promise.resolve().then(fn),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("deadline")),ms);})]);}finally{clearTimeout(timer);}
}
async function readSmall(stream,max){
 if(!stream)throw Error("body");
 const reader=stream.getReader(),chunks=[];let size=0;
 try{
  const work=async()=>{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>max)throw Error("size");chunks.push(value);}
  const bytes=new Uint8Array(size);let i=0;for(const c of chunks){bytes.set(c,i);i+=c.byteLength;}return new TextDecoder("utf-8",{fatal:true,ignoreBOM:true}).decode(bytes);};
  return await bounded(work,1000);
 }finally{void reader.cancel().catch(()=>{});}
}
export function lockedIdentityHandler(){return async req=>reply(503,req.headers.get("origin")||"");}
function createIdentityAdmission({mode,request,readSecret,runProbe,publishableKey}={}){
 if((mode!=="isolated-acceptance"&&(mode!=="hosted-review"||!HOSTED_IDENTITY_HTTP_UNLOCKED))||typeof request!=="function"||(mode==="isolated-acceptance"&&request===globalThis.fetch)||typeof readSecret!=="function"||typeof runProbe!=="function"||typeof publishableKey!=="string"||!publishableKey)throw Error("Identity admission locked");
 const rpc=async(name,bearer,body)=>{
  const controller=new AbortController();try{
   return await bounded(async()=>{
    const r=await request(BASE+"/rest/v1/rpc/"+name,{method:"POST",redirect:"error",credentials:"omit",cache:"no-store",signal:controller.signal,headers:{apikey:publishableKey,authorization:bearer,"content-type":"application/json"},body:JSON.stringify(body)});
    if(!r.ok||r.redirected)return null;
    return JSON.parse(await readSmall(r.body,256));
   },1500);
  }finally{controller.abort();}
 };
 return async req=>{
  const origin=req.headers.get("origin")||"";
  if(!ORIGINS.has(origin))return reply(403,origin);
  if(req.method==="OPTIONS")return new Response(null,{status:204,headers:reply(200,origin).headers});
  if(req.method!=="POST")return reply(405,origin);
  const bearer=req.headers.get("authorization")||"";
  if(bearer.length>8192||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(bearer))return reply(403,origin);
  if(req.headers.get("content-type")!=="application/json"||req.headers.has("content-encoding"))return reply(400,origin);
  let ticket;try{ticket=bodyPattern.exec(await readSmall(req.body,256))?.[1];}catch{return reply(400,origin);}
  if(!ticket)return reply(400,origin);
  try{
   if(await rpc("hag_admin_access_state",bearer,{})!=="authorized")return reply(403,origin);
   // This RPC must commit before any SMS credential is loaded. No retry.
   if(await rpc("hag_sms_identity_consume",bearer,{p_ticket:ticket})!==true)return reply(403,origin);
   const config={url:readSecret("HAG_SMS_INBOUND_DATABASE_URL"),ca:readSecret("HAG_DATABASE_CA_PEM")};
   if(typeof config.url!=="string"||typeof config.ca!=="string")return reply(503,origin);
   const result=await bounded(()=>runProbe(Object.freeze({lane:"inbound",config:Object.freeze(config)})),7500);
   if(result?.passed!==true||result.lane!=="inbound"||result.readOnly!==true||result.rollbackRequested!==true||result.connectionClosed!==true||result.exactRole!==true||result.exactLegacyFunctionAllowlist!==true||result.backendTls!==true)return reply(503,origin);
   // No arbitrary result data is serialized, and no secret appears in errors.
   return reply(200,origin,{ok:true,lane:"inbound",readOnly:true,rollbackRequested:true,connectionClosed:true,exactRole:true,exactLegacyFunctionAllowlist:true,backendTls:true,independentCleanupRequired:true});
  }catch{return reply(503,origin);}
 };
}

export function createIdentityAdmissionFixture(args){
 if(args?.mode!=="isolated-acceptance")throw Error("Identity admission locked");
 return createIdentityAdmission(args);
}
export function createHostedIdentityAdmission(args){
 if(!HOSTED_IDENTITY_HTTP_UNLOCKED)return lockedIdentityHandler();
 return createIdentityAdmission({...args,mode:"hosted-review"});
}
