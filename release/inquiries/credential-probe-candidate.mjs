// Fixed-purpose diagnostic; never returns tokens, passwords, provider errors or PII.
export const INQUIRY_CREDENTIAL_PROBE_RELEASED=false;
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co";
const RPC=BASE+"/rest/v1/rpc/hag_native_inquiry_credential_check";
const AUTH=BASE+"/auth/v1/token?grant_type=password";
const LOGOUT=BASE+"/auth/v1/logout?scope=local";
const ROUTES=new Set(["/functions/v1/hag-inquiry-credential-check","/hag-inquiry-credential-check"]);
const origins=new Set(["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"]);
const lanes=["ingress","worker","broker"];
const jwt=v=>typeof v==="string"&&v.length<=8192&&/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(v);
export function createCredentialProbe({mode,read,request}={}){
 const response=(status,origin,body)=>new Response(body===undefined?null:JSON.stringify(body),{status,headers:{"Cache-Control":"no-store","Content-Type":"application/json",...(origins.has(origin)?{"Access-Control-Allow-Origin":origin,"Vary":"Origin"}:{})}});
 if((mode!=="isolated"&&!(mode==="hosted-review"&&INQUIRY_CREDENTIAL_PROBE_RELEASED))||typeof read!=="function"||typeof request!=="function"||(mode==="isolated"&&request===globalThis.fetch))return async()=>response(503);
 async function post(url,headers,body,max=32768){
  const c=new AbortController();let timer,reader;
  const stop=new Promise((_,reject)=>{timer=setTimeout(()=>{c.abort();reject(Error("Unavailable"));},4000);});
  try{
   const r=await Promise.race([request(url,{method:"POST",headers:{"Content-Type":"application/json",...headers},body:JSON.stringify(body),signal:c.signal,redirect:"error",credentials:"omit",cache:"no-store"}),stop]);
   if(r.redirected||r.status!==200||!r.body)return null;
   reader=r.body.getReader();let total=0;const parts=[];
   for(;;){const {done,value}=await Promise.race([reader.read(),stop]);if(done)break;total+=value.byteLength;if(total>max)return null;parts.push(value);}
   const bytes=new Uint8Array(total);let at=0;for(const p of parts){bytes.set(p,at);at+=p.byteLength;}
   return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  }catch{return null;}finally{clearTimeout(timer);c.abort();if(reader)void reader.cancel().catch(()=>{});}
 }
 const proof=(pub,token,lane)=>post(RPC,{apikey:pub,Authorization:"Bearer "+token},{p_lane:lane},16);
 async function logout(pub,token){
  const c=new AbortController();let timer;
  try{const stop=new Promise((_,reject)=>{timer=setTimeout(()=>{c.abort();reject(Error("Unavailable"));},3000);});const r=await Promise.race([request(LOGOUT,{method:"POST",headers:{apikey:pub,Authorization:"Bearer "+token},signal:c.signal,redirect:"error",credentials:"omit",cache:"no-store"}),stop]);return !r.redirected&&(r.status===204||r.status===200);}
  catch{return false;}finally{clearTimeout(timer);c.abort();}
 }
 async function one(pub,lane){
  let token=null,verified=false,closed=false;
  try{
   const prefix="HAG_INQUIRY_"+lane.toUpperCase()+"_MACHINE_",email=read(prefix+"EMAIL"),password=read(prefix+"PASSWORD");
   if(email!=="inquiry-"+lane+"@heartlandathleticsgroup.com"||typeof password!=="string"||password.length<32||password.length>128)return false;
   const r=await post(AUTH,{apikey:pub},{email,password});
   if(!jwt(r?.access_token))return false;
   token=r.access_token;
   verified=r.user?.email===email&&(await proof(pub,token,lane))===true;
  }catch{verified=false;}finally{if(token)closed=await logout(pub,token);}
  return verified&&closed;
 }
 return async req=>{
  const origin=req.headers.get("origin");
  const url=new URL(req.url);
  // Supabase may strip the gateway prefix before delivering the request.
  if(!ROUTES.has(url.pathname)||url.search||url.hash||(origin!==null&&!origins.has(origin)))return response(403,origin);
  if(req.method==="OPTIONS"&&origins.has(origin)&&req.headers.get("access-control-request-method")==="POST")return new Response(null,{status:204,headers:{"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Methods":"POST","Access-Control-Allow-Headers":"authorization,content-type,apikey","Cache-Control":"no-store","Vary":"Origin"}});
  const bearer=req.headers.get("authorization")||"";
  if(req.method!=="POST"||!bearer.startsWith("Bearer ")||!jwt(bearer.slice(7))||req.headers.get("content-type")!=="application/json")return response(403,origin);
  // No request body is consumed or used; a non-empty payload cannot influence the operation.
  const pub=read("HAG_PROJECT_PUBLISHABLE_KEY");
  if(typeof pub!=="string"||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(pub))return response(503,origin);
  if(await proof(pub,bearer.slice(7),"owner")!==true)return response(403,origin);
  const results=await Promise.all(lanes.map(lane=>one(pub,lane)));
  const turnstile=typeof read("HAG_INQUIRY_TURNSTILE_SECRET")==="string"&&read("HAG_INQUIRY_TURNSTILE_SECRET").length>0;
  return response(results.every(Boolean)&&turnstile?200:503,origin,{ingress:results[0],worker:results[1],broker:results[2],turnstileConfigured:turnstile});
 };
}
