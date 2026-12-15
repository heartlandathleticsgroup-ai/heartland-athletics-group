// Isolated acceptance only. No fetch, credentials, environment reads, send API or hosted entrypoint.
import {validateExactForm} from "../../gmail/runtime/twilio-signature.mjs";
import {Buffer} from "node:buffer";
export const SMS_BACKEND_RELEASE_UNLOCKED=false;
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/";
export const INBOUND_URL=BASE+"hag-twilio-inbound",STATUS_URL=BASE+"hag-twilio-status";
const sid=(v,p)=>typeof v==="string"&&new RegExp("^"+p+"[a-fA-F0-9]{32}$").test(v);
const phone=v=>typeof v==="string"&&/^\+1[2-9][0-9]{9}$/.test(v);
const statuses=new Set(["accepted","queued","sending","sent","delivered","undelivered","failed","canceled"]);
const stops=new Set(["STOP","STOPALL","UNSUBSCRIBE","CANCEL","END","QUIT","HALT","REVOKE","OPT OUT","OPTOUT"]);
const reply=(status,xml=false)=>new Response(xml?'<?xml version="1.0" encoding="UTF-8"?><Response/>':null,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff",...(xml?{"Content-Type":"text/xml; charset=utf-8"}:{})}});
async function read(req){
 const len=req.headers.get("content-length");
 if(!req.body||req.headers.has("content-encoding")||len!==null&&(!/^\d+$/.test(len)||Number(len)>16384)||!/^application\/x-www-form-urlencoded(?:\s*;\s*charset=utf-8)?$/i.test(req.headers.get("content-type")||""))return null;
 const reader=req.body.getReader(),chunks=[];let size=0,timer;
 try{
 const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("timeout")),2000)});
 while(true){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>16384)return null;chunks.push(value);}
 const raw=new TextDecoder("utf-8",{fatal:true}).decode(Buffer.concat(chunks));
 if(/%(?![0-9a-f]{2})/i.test(raw))return null;
 // Reject malformed percent-encoded UTF-8 before URLSearchParams can replace it.
 for(const part of raw.split("&"))decodeURIComponent(part.replace(/\+/g," "));
 const params=new URLSearchParams(raw),keys=[...params.keys()];
 if(keys.length>100||new Set(keys).size!==keys.length||keys.some(k=>!k||k.length>128))return null;
 return params;
 }finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
}
function classify(p){
 const body=p.get("Body")??"", keyword=body.trim().toUpperCase(),opt=p.get("OptOutType");
 if(opt==="STOP"||stops.has(keyword))return {kind:"stop",code:null,review:null};
 if(opt!==null&&!["START","HELP"].includes(opt))return {kind:"review",code:null,review:"Unrecognized provider opt-out classification"};
 if(opt==="HELP"||["HELP","INFO"].includes(keyword))return {kind:"help",code:null,review:null};
 if(["START","UNSTOP"].includes(keyword))return {kind:"start",code:null,review:null};
 if(opt==="START")return {kind:"review",code:null,review:"Unverified toll-free unblock keyword"};
 const join=body.trim().match(/^JOIN\s+([a-f0-9]{24})$/i);
 if(join&&p.get("NumMedia")==="0")return {kind:"join",code:join[1].toLowerCase(),review:null};
 // Malformed JOIN is not a consent or opt-out request by itself. Treat as a
 // non-enrolling review; never retain a possible capability in review text.
 return {kind:"review",code:null,review:/^\s*JOIN\b/i.test(body)?"Invalid JOIN format (code withheld)":body.replace(/\b[a-f0-9]{24,}\b/gi,"[redacted]").slice(0,1600)};
}
export function createAuthenticatedWebhook({accountSid,serviceSid,number,authToken,inboundQuery,receiptQuery}){
 if(!sid(accountSid,"AC")||!sid(serviceSid,"MG")||!phone(number)||!/^([A-Za-z0-9]){32}$/.test(authToken||"")||typeof inboundQuery!=="function"||typeof receiptQuery!=="function"||inboundQuery===receiptQuery)throw Error("SMS runtime locked or invalid isolated configuration");
 const scalar=async(query,sql,args)=>{const r=await query(sql,args);return r?.rows?.length===1&&r.rows[0]?.value===true;};
 async function handle(req,isInbound){
 const url=isInbound?INBOUND_URL:STATUS_URL;
 if(req.url!==url||req.method!=="POST"||req.headers.has("origin"))return reply(403);
 let p;try{p=await read(req)}catch{return reply(400)}
 if(!p)return reply(400);
 if(!validateExactForm({url,params:p,authToken,signature:req.headers.get("x-twilio-signature")}))return reply(403);
 const destination=p.get(isInbound?"From":"To"),messageSid=p.get("MessageSid");
 // A signed account + exact registered sender binds callbacks without optional service metadata.
 // A present conflicting service is always denied.
 if(p.get("AccountSid")!==accountSid||(p.has("MessagingServiceSid")&&p.get("MessagingServiceSid")!==serviceSid)||p.get(isInbound?"To":"From")!==number||!phone(destination)||!sid(messageSid,"SM"))return reply(403);
 try{
 if(isInbound){
  if(!p.has("Body")||!/^\d{1,3}$/.test(p.get("NumMedia")||""))return reply(400);
  const {kind,code,review}=classify(p);
  // Empty TwiML: carrier/Twilio owns STOP/START/HELP responses. JOIN acknowledgement
  // is handled by the existing gated, budgeted, durable outbox, never inline.
  return await scalar(inboundQuery,"select hag_private.sms_inbound_event($1,$2,$3,$4,$5) as value",[messageSid,destination,kind,code,review])?reply(200,true):reply(503);
 }
 const status=p.get("MessageStatus"),error=p.get("ErrorCode")||null;
 if(!statuses.has(status)||error!==null&&!/^\d{1,8}$/.test(error))return reply(400);
 return reply(await scalar(receiptQuery,"select hag_private.sms_webhook_receipt($1,$2,$3,$4) as value",[messageSid,destination,status,error])?204:503);
 }catch{return reply(503);}
 }
 return Object.freeze({inbound:req=>handle(req,true),status:req=>handle(req,false)});
}

export function createSmsBackendFixture({mode,...config}){
 if(mode!=="isolated-acceptance")throw Error("SMS runtime locked");
 return createAuthenticatedWebhook(config);
}
