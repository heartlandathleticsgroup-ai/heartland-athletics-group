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
 return async({url,method,body,signature}={})=>{
  if(method!=="POST"||typeof body!=="string"||Buffer.byteLength(body)>65536||typeof url!=="string")return 400;
  const hash=createHash("sha256").update(body,"utf8").digest("hex");
  if(url!==EVENT_URL+"?bodySHA256="+hash||!equal(signature,createHmac("sha1",authToken).update(url).digest("base64")))return 403;
  let batch;try{batch=JSON.parse(body)}catch{return 400;}
  if(!Array.isArray(batch)||batch.length<1||batch.length>50)return 400;
  const records=[];
  for(const e of batch){
   const d=e?.data;
   if(e?.type!==INBOUND_EVENT||e.specversion!=="1.0"||e.dataschema!==EVENT_SCHEMA||!sid(e.id,"NO")||!d||d.eventName!==INBOUND_EVENT||!sid(d.messageSid,"SM")||!phone(d.from)||typeof d.timestamp!=="string"||!Number.isFinite(Date.parse(d.timestamp)))return 400;
   // Account stream may contain unrelated traffic: never route it to H.A.G.
   if(d.accountSid!==accountSid||d.messagingServiceSid!==serviceSid||d.to!==number)continue;
   if(Date.parse(d.timestamp)>Date.now()+60000)return 400;
   const keyword=typeof d.body==="string"?d.body.trim().toUpperCase():"";
   if(d.optOutType==="STOP"||stops.has(keyword))records.push({messageSid:d.messageSid,destination:d.from,kind:"stop"});
   // START/YES/UNSTOP/HELP/JOIN never mutate consent here. Async delivery
   // may be out of order. Ignore duplicate response generation entirely.
  }
  try{for(const rec of records)if(await recordStop(Object.freeze(rec))!==true)return 503;return 200;}catch{return 503;}
 };
}
