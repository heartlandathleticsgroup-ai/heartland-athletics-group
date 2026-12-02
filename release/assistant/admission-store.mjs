// Candidate only: no production route or binding is enabled by this module.
export const WINDOW_MS=60_000, REPLAY_MS=600_000, CLIENT_CAP=3, GLOBAL_CAP=30;
const hex=/^[a-f0-9]{64}$/;
export function initAdmission(storage){
 storage.sql.exec("create table if not exists admission_v1(token text primary key, client text not null, admitted integer not null)");
 storage.sql.exec("create index if not exists admission_v1_time on admission_v1(admitted)");
 storage.sql.exec("create index if not exists admission_v1_client_time on admission_v1(client,admitted)");
}
export function admitOnce(storage,{tokenDigest,clientDigest},now=Date.now()){
 if(!hex.test(tokenDigest||"")||!hex.test(clientDigest||"")||!Number.isSafeInteger(now)||now<0)return false;
 return storage.transactionSync(()=>{
  const sql=storage.sql;
  sql.exec("delete from admission_v1 where admitted<=?",now-REPLAY_MS);
  if(sql.exec("select token from admission_v1 where token=?",tokenDigest).toArray().length)return false;
  const count=(q,...p)=>sql.exec(q,...p).toArray()[0]?.n;
  const total=count("select count(*) as n from admission_v1 where admitted>?",now-WINDOW_MS);
  const client=count("select count(*) as n from admission_v1 where client=? and admitted>?",clientDigest,now-WINDOW_MS);
  if(![total,client].every(x=>Number.isSafeInteger(x)&&x>=0)||total>=GLOBAL_CAP||client>=CLIENT_CAP)return false;
  sql.exec("insert into admission_v1(token,client,admitted) values(?,?,?)",tokenDigest,clientDigest,now);
  return true;
 });
}
export function canonicalIp(value){
 if(typeof value!=="string"||value.length>64||!value)return null;
 if(/^(?:0|[1-9][0-9]{0,2})(?:\.(?:0|[1-9][0-9]{0,2})){3}$/.test(value)){
  const parts=value.split(".").map(Number);return parts.every(x=>x<=255)?parts.join("."):null;
 }
 if(!value.includes(":")||!/^[0-9a-f:.]+$/i.test(value))return null;
 try{
  const normalized=new URL("https://["+value+"]/").hostname.slice(1,-1);
  // Normalize IPv4-mapped IPv6 too, preventing alternate representations.
  const mapped=normalized.match(/^::ffff:([a-f0-9]{1,4}):([a-f0-9]{1,4})$/);
  if(mapped){const a=parseInt(mapped[1],16),b=parseInt(mapped[2],16);return [a>>8,a&255,b>>8,b&255].join(".")}
  return normalized;
 }catch{return null}
}
export async function clientDigest(ip,secret){
 const canonical=canonicalIp(ip);
 if(!canonical||typeof secret!=="string"||secret.length<40||secret.length>256)return null;
 const encoder=new TextEncoder(),key=await crypto.subtle.importKey("raw",encoder.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
 const signature=await crypto.subtle.sign("HMAC",key,encoder.encode("hag-admission-v1:"+canonical));
 return Array.from(new Uint8Array(signature),v=>v.toString(16).padStart(2,"0")).join("");
}
// Only wire this on a verified direct Cloudflare edge route; never trust forwarded
// headers from a proxy, cross-zone Worker, or generic reverse proxy. No raw IP is stored.
export function createEdgeAdmission({binding,hmacSecret,directEdgeVerified=false}={}){
 return async({request,tokenDigest})=>{
  if(directEdgeVerified!==true||!binding||!hex.test(tokenDigest||"")||!request?.cf||typeof request.cf.colo!=="string"||request.headers.has("cf-worker"))return false;
  try{
   const client=await clientDigest(request.headers.get("cf-connecting-ip"),hmacSecret);
   if(!client)return false;
   const stub=binding.get(binding.idFromName("hag-assistant-admission-global-v1"));
   const r=await stub.fetch("https://admission.internal/admit",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({tokenDigest,clientDigest:client})});
   return r.ok&&(await r.json()).ok===true;
  }catch{return false}
 };
}
export class AssistantAdmission{
 constructor(ctx){this.storage=ctx.storage;initAdmission(this.storage)}
 async fetch(req){
  if(req.method!=="POST"||new URL(req.url).pathname!=="/admit")return Response.json({ok:false},{status:404});
  try{
   // Binding-only endpoint; nevertheless reject oversized streams before parsing.
   const reader=req.body?.getReader();if(!reader)return Response.json({ok:false},{status:400});
   const chunks=[];let size=0;try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>512)throw Error("size");chunks.push(value)}}finally{await reader.cancel().catch(()=>{})}
   const bytes=new Uint8Array(size);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.length}
   const b=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
   if(!b||Array.isArray(b)||Object.keys(b).sort().join(",")!=="clientDigest,tokenDigest")return Response.json({ok:false},{status:400});
   // Schedule expiry even if traffic ceases. A failed alarm operation denies admission.
   if(await this.storage.getAlarm()===null)await this.storage.setAlarm(Date.now()+REPLAY_MS);
   return Response.json({ok:admitOnce(this.storage,b)});
  }catch{return Response.json({ok:false},{status:503})}
 }
 async alarm(){
  const now=Date.now();
  const next=this.storage.transactionSync(()=>{
   this.storage.sql.exec("delete from admission_v1 where admitted<=?",now-REPLAY_MS);
   return this.storage.sql.exec("select min(admitted) as oldest from admission_v1").toArray()[0]?.oldest;
  });
  if(Number.isSafeInteger(next))await this.storage.setAlarm(Math.max(now+1000,next+REPLAY_MS));
 }
}
