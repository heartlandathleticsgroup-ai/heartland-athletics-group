// Isolated suppression-only Event Streams candidate. No hosted route, secret
// reads, subscription creation, live transport, or automated consent restoration.
import {createHash,createHmac,timingSafeEqual} from "node:crypto";
import {Buffer} from "node:buffer";
export const TOLLFREE_EVENT_STREAM_UNLOCKED=false;
export const INBOUND_EVENT="com.twilio.messaging.inbound-message.received";
export const EVENT_SCHEMA="https://events-schemas.twilio.com/Messaging.InboundMessageV1/8";
export const EVENT_URL="https://fixture.invalid/hag-twilio-suppression";
const sid=(s,p)=>typeof s==="string"&&new RegExp("^"+p+"[a-fA-F0-9]{32}$").test(s);
const phone=s=>typeof s==="string"&&/^\+1[2-9][0-9]{9}$/.test(s);
const stops=new Set(["STOP","STOPALL","CANCEL","QUIT","OPTOUT","UNSUBSCRIBE","REVOKE","END","OPT OUT","HALT"]);
const equal=(a,b)=>typeof a==="string"&&typeof b==="string"&&Buffer.byteLength(a)===Buffer.byteLength(b)&&timingSafeEqual(Buffer.from(a),Buffer.from(b));
export function createSuppressionEventFixture({mode,accountSid,serviceSid,number,authToken,recordStop}){
 if(mode!=="isolated-acceptance"||!sid(accountSid,"AC")||!sid(serviceSid,"MG")||!phone(number)||!sid("AC"+authToken,"AC")||typeof recordStop!=="function")throw Error("Event stream locked");
 // Caller supplies bounded raw bytes and exact external URL. This is not an
 // HTTP server. Future hosted adapter must enforce streaming cap and deadline.
 return async({url,method,body,signature,deadlineAt=Date.now()+4000}={})=>{
  const end=Math.min(deadlineAt,Date.now()+4000);
  if(method!=="POST"||typeof body!=="string"||Buffer.byteLength(body)>65536||typeof url!=="string")return 400;
  const hash=createHash("sha256").update(body,"utf8").digest("hex");
  if(url!==EVENT_URL+"?bodySHA256="+hash||!equal(signature,createHmac("sha1",authToken).update(url).digest("base64")))return 403;
  let batch;try{batch=JSON.parse(body)}catch{return 503;}
  if(!Array.isArray(batch)||batch.length<1||batch.length>50)return 503;
  const records=[];
  for(const e of batch){
   const d=e?.data;
   if(e?.type!==INBOUND_EVENT||e.specversion!=="1.0"||e.dataschema!==EVENT_SCHEMA||!(sid(e.id,"NO")||sid(e.id,"EZ"))||!d||d.eventName!==INBOUND_EVENT||!sid(d.messageSid,"SM")||!phone(d.from)||typeof d.timestamp!=="string"||!Number.isFinite(Date.parse(d.timestamp)))return 503;
   // Account stream may contain unrelated traffic: never route it to H.A.G.
   if(d.accountSid!==accountSid||d.to!==number)continue;
   // Never silently acknowledge a matching sender with absent/conflicting service identity.
   // Hold for provider review; no unverified event can renew coverage.
   if(d.messagingServiceSid!==serviceSid)return 503;
   if(Date.parse(d.timestamp)>Date.now()+60000)return 503;
   const keyword=typeof d.body==="string"?d.body.trim().toUpperCase():"";
   if(d.optOutType==="STOP"||stops.has(keyword))records.push({eventId:e.id,messageSid:d.messageSid,destination:d.from,observedAt:d.timestamp,kind:"stop"});
   // START/YES/UNSTOP/HELP/JOIN never mutate consent here. Async delivery
   // may be out of order. Ignore duplicate response generation entirely.
  }
  try{for(const rec of records){
   const remaining=end-Date.now();if(remaining<=0)return 503;
   let timer;try{
    const result=await Promise.race([Promise.resolve().then(()=>recordStop(Object.freeze(rec))),new Promise(resolve=>{timer=setTimeout(()=>resolve(false),remaining);})]);
    if(result!==true)return 503;
   }finally{clearTimeout(timer);}
  }return 200;}catch{return 503;}
 };
}

// Bounded raw HTTP ingestion, still fixture-only. Verify exact URL and raw UTF-8
// bytes before parsing; authenticated malformed events are retried, not dropped.
export function createBoundedSuppressionHandler({mode,...cfg}){
 const ingest=createSuppressionEventFixture({mode,...cfg});
 return async req=>{
  const deadlineAt=Date.now()+4000;
  if(req.method!=="POST"||req.headers.has("origin")||req.headers.has("content-encoding")||
   !/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(req.headers.get("content-type")||""))return new Response(null,{status:403});
  const len=req.headers.get("content-length");
  if(len!==null&&(!/^\d+$/.test(len)||Number(len)>65536))return new Response(null,{status:429});
  if(!req.body)return new Response(null,{status:400});
  const reader=req.body.getReader();let timer,size=0;const chunks=[];
  try{
   const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("event read deadline")),2000);});
   while(true){
    const {done,value}=await Promise.race([reader.read(),deadline]);if(done)break;
    size+=value.byteLength;if(size>65536)return new Response(null,{status:429});chunks.push(value);
   }
   const bytes=Buffer.concat(chunks);
   const body=new TextDecoder("utf-8",{fatal:true,ignoreBOM:true}).decode(bytes);
   const status=await ingest({url:req.url,method:req.method,body,signature:req.headers.get("x-twilio-signature"),deadlineAt});
   return new Response(null,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
  }catch{return new Response(null,{status:503});}
  finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
 };
}
// One durable transaction per event. No batch-wide destination locks.
export function createCarrierRecordFixture({mode,transaction}){
 if(mode!=="isolated-acceptance"||typeof transaction!=="function")throw Error("Carrier recorder locked");
 return async rec=>{
  if(rec?.kind!=="stop")return false;
  try{return await transaction(async q=>{
   await q("set local statement_timeout = '2000ms'",[]);
   await q("set local lock_timeout = '1000ms'",[]);
   await q("set local role hag_sms_inbound",[]);
   const proof=await q("select session_user::text as login, current_user::text as capability",[]);
   if(proof?.rows?.length!==1||proof.rows[0].login!=="hag_sms_inbound_login"||proof.rows[0].capability!=="hag_sms_inbound")throw Error("Carrier identity rejected");
   const result=await q("select hag_private.sms_carrier_stop_entry($1,$2,$3,$4::timestamptz) as value",[rec.eventId,rec.messageSid,rec.destination,rec.observedAt]);
   return result?.rows?.length===1&&result.rows[0].value===true;
  });}catch{return false;}
 };
}
