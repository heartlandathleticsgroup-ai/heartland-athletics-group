// Review-only RFC 8058 contract. No production route, credentials, or transport.
import {communicationsMode} from "./communications-mode.mjs";
export const ONE_CLICK_RELEASE_UNLOCKED=false;
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-subscriptions/one-click/";
const tokenOk=t=>typeof t==="string"&&/^[a-f0-9]{64}$/.test(t);
const res=status=>new Response(null,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer","X-Content-Type-Options":"nosniff"}});
// The existing communications lock and dedicated one-click source lock must both be open for release.
export function oneClickMode(mode){
 return mode==="isolated-acceptance"||(ONE_CLICK_RELEASE_UNLOCKED&&communicationsMode(mode));
}
export function oneClickTokenFromBody(body){
 if(typeof body!=="string")throw Error("Invalid email body");
 const matches=[...body.matchAll(/(?:^|\r?\n)Unsubscribe: https:\/\/heartlandathleticsgroup\.com\/preferences\/#unsubscribe:([a-f0-9]{64})(?=\r?\n|$)/g)];
 if(matches.length!==1)throw Error("Exactly one unsubscribe link required");
 return matches[0][1];
}
export function oneClickHeaders(token){
 if(!tokenOk(token))throw Error("Invalid unsubscribe capability");
 return Object.freeze(["List-Unsubscribe: <"+BASE+token+">","List-Unsubscribe-Post: List-Unsubscribe=One-Click"]);
}
async function boundedBody(req){
 const length=req.headers.get("content-length");
 if(length!==null&&(!/^\d+$/.test(length)||Number(length)>2048))throw Error("Invalid length");
 if(!req.body)throw Error("Missing body");
 const reader=req.body.getReader();let timer;const chunks=[];let total=0;
 try{
  const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Timeout")),2000);});
  while(true){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;total+=value.byteLength;if(total>2048)throw Error("Invalid length");chunks.push(value);}
  const out=new Uint8Array(total);let at=0;for(const c of chunks){out.set(c,at);at+=c.byteLength;}
  return out;
 }finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
}
async function validForm(req){
 const type=req.headers.get("content-type")||"";
 if(req.headers.has("content-encoding"))return false;
 if(!/^application\/x-www-form-urlencoded(?:;\s*charset=utf-8)?$/i.test(type)&&!/^multipart\/form-data;\s*boundary=(?:"[A-Za-z0-9'()+_,./:=?-]{1,70}"|[A-Za-z0-9'()+_,./:=?-]{1,70})$/i.test(type))return false;
 const raw=await boundedBody(req);
 const form=await new Response(raw,{headers:{"Content-Type":type}}).formData();
 const entries=[...form.entries()];
 return entries.length===1&&entries[0][0]==="List-Unsubscribe"&&entries[0][1]==="One-Click";
}
// Use a dedicated opt-out admission lane. The injected redeem must be a durable
// unsubscribe-purpose capability consumer; no new token or subscriber is issued.
// Invalid/expired/already used tokens receive the same empty response.
// Gateway access-log redaction and real DKIM header coverage are separate gates.
export function createOneClickCandidate({mode,admit,redeem}){
 if(!oneClickMode(mode)||typeof admit!=="function"||typeof redeem!=="function")throw Error("One-click runtime disabled");
 return async req=>{
  try{
   const u=new URL(req.url);
   if(u.search||u.hash||u.username||u.password||!u.href.startsWith(BASE))return res(404);
   const token=u.href.slice(BASE.length);if(!tokenOk(token))return res(404);
   // GET/HEAD link scanning never consumes a capability.
   if(req.method==="GET"||req.method==="HEAD")return res(405);
   if(req.method!=="POST"||req.headers.has("cookie")||req.headers.has("authorization"))return res(403);
   if(!await admit())return res(429);
   let valid;try{valid=await validForm(req);}catch{return res(400);}
   if(!valid)return res(400);
   await redeem(token,"unsubscribe");
   return res(204);
  }catch{return res(503);}
 };
}
export function disabledOneClick(){return async()=>res(503);}
