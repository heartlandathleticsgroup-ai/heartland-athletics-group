// Email-only hosted acceptance. No Gmail provider, queue claim, enrollment,
// preference mutation, SMS intake, OAuth or campaign imports/operations.
import {createReleaseExecutor} from "./runtime/driver.mjs";
import {createSignedWorkerFixture,WORKER_URL} from "./runtime/signed-worker-candidate.mjs";
import {parsePublicSportCatalog} from "./runtime/sport-contract.mjs";
const API="https://unrqbfngcgvqnytxbtgj.supabase.co", ORIGIN="https://heartlandathleticsgroup.com";
const headers={"Content-Type":"application/json","Cache-Control":"no-store","Referrer-Policy":"no-referrer","X-Content-Type-Options":"nosniff","Vary":"Origin"};
const reply=(status,body,cors=false)=>new Response(JSON.stringify(body),{status,headers:{...headers,...(cors?{"Access-Control-Allow-Origin":ORIGIN}:{})}});
async function exactCatalogBody(req){
 if(req.headers.has("content-encoding")||!/^application\/json(?:;\s*charset=utf-8)?$/i.test(req.headers.get("content-type")||""))return false;
 const reader=req.body?.getReader();if(!reader)return false;
 let size=0,timer;const chunks=[];
 try{
  const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("timeout")),1000)});
  for(;;){const {done,value}=await Promise.race([reader.read(),deadline]);if(done)break;size+=value.byteLength;if(size>128)return false;chunks.push(value);}
  const bytes=new Uint8Array(size);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.byteLength;}
  const v=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  return v&&typeof v==="object"&&!Array.isArray(v)&&Object.keys(v).length===1&&v.action==="sport-catalog";
 }catch{return false;}finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
}
function normalize(req,slug){
 const u=new URL(req.url);
 if(u.search||![("/"+slug),("/functions/v1/"+slug)].includes(u.pathname))return null;
 return new Request(API+"/functions/v1/"+slug,req);
}
export function createEmailAcceptance({kind,postgres,read,clock=Date.now}){
 if(!["worker","preferences"].includes(kind)||typeof postgres!=="function"||typeof read!=="function")throw Error("Invalid acceptance configuration");
 let busy=false;
 const execute=async(query,args)=>{
  if(busy)throw Error("Busy");
  busy=true;let executor;
  try{
   executor=createReleaseExecutor({postgres,url:read(kind==="worker"?"HAG_GMAIL_DISPATCH_DATABASE_URL":"HAG_SUBSCRIPTION_DATABASE_URL"),ca:read("HAG_DATABASE_CA_PEM"),kind:kind==="worker"?"dispatch":"gateway"});
   const r=await executor.execute(query,args);if(r?.rows?.length!==1)throw Error("Unexpected result");return r.rows[0].value;
  }finally{try{if(executor)await executor.close();}finally{busy=false;}}
 };
 // Require actual HMAC and restricted database admission denial; never pump.
 if(kind==="worker")return async req=>{
  try{
   const canonical=normalize(req,"hag-gmail-worker");if(!canonical)return reply(403,{ok:false});
   if(canonical.method==="GET"||canonical.method==="POST"&&!["x-hag-timestamp","x-hag-nonce","x-hag-signature"].some(n=>canonical.headers.has(n)))return reply(503,{ok:false,disabled:true});
   const worker=createSignedWorkerFixture({mode:"isolated-acceptance",key:read("HAG_GMAIL_WORKER_KEY"),clock,ready:async()=>true,
    consume:async(nonce,stamp)=>{
     const result=await execute("select hag_private.gmail_external_admit($1::uuid,$2::bigint) as value",[nonce,stamp]);
     if(result!==false)throw Error("Expected disabled admission");
     return false;
    },pump:async()=>{throw Error("Acceptance cannot dispatch");}});
   return await worker(canonical);
  }catch{return reply(503,{ok:false});}
 };
 // Only public, non-sensitive sport catalog; no subscriber methods reachable.
 // Apply same conservative process bucket and durable gateway budget.
 let window=-1,count=0;
 return async req=>{
  try{
   const canonical=normalize(req,"hag-subscriptions");if(!canonical)return reply(403,{ok:false});
   if(canonical.method==="GET")return reply(503,{ok:false,disabled:true});
   if(canonical.headers.get("origin")!==ORIGIN)return reply(403,{ok:false});
   if(canonical.method==="OPTIONS"&&canonical.headers.get("access-control-request-method")==="POST"&&canonical.headers.get("access-control-request-headers")==="content-type")return new Response(null,{status:204,headers:{...headers,"Access-Control-Allow-Origin":ORIGIN,"Access-Control-Allow-Methods":"POST","Access-Control-Allow-Headers":"Content-Type"}});
   if(canonical.method!=="POST"||!await exactCatalogBody(canonical))return reply(400,{ok:false},true);
   const minute=Math.floor(clock()/60000);if(minute!==window){window=minute;count=0;}if(++count>10)return reply(429,{ok:false},true);
   // Read-only catalog query; the existing runtime's durable budgets remain
   // authoritative for later live signup. Acceptance does not collect PII.
   const catalog=await execute("select hag_private.sport_public_catalog() as value",[]);
   parsePublicSportCatalog(catalog);
   return reply(200,{catalog},true);
  }catch{return reply(503,{ok:false},true);}
 };
}
