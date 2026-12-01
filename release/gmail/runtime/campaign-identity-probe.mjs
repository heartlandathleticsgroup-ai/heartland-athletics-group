// Temporary hosted acceptance entrypoint. No provider, claim, prepare, authorize or send path.
import {createHash,timingSafeEqual,randomUUID} from "node:crypto";
import {Buffer} from "node:buffer";
import {createRestrictedCampaignExecutor} from "./campaign-restricted-driver-candidate.mjs";
import {campaignRouteMatches} from "./campaign-route.mjs";
const uuid=s=>typeof s==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[0-9a-f]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(s);
const hex=s=>typeof s==="string"&&/^[a-f0-9]{64}$/.test(s);
const response=status=>new Response(null,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
// Fixed diagnostic labels only. No input values are returned or logged.
export function probeRequestReason(req,{expectedHash,expiresAt,clock=Date.now,hostedRoute=false}){
 if(clock()>=expiresAt)return "expired";
 if(!campaignRouteMatches(req.url,hostedRoute))return "url-mismatch";
 if(req.method!=="POST")return "method-mismatch";
 if(req.headers.has("origin"))return "origin-present";
 if(req.headers.has("content-encoding"))return "encoding-present";
 if(["x-hag-campaign-native-nonce","x-hag-campaign-native-proof","x-hag-signature"].some(n=>req.headers.has(n)))return "conflicting-auth";
 const nonce=req.headers.get("x-hag-acceptance-nonce"),proof=req.headers.get("x-hag-acceptance-proof");
 if(!uuid(nonce))return "nonce-invalid";
 if(!hex(proof))return "proof-format";
 if(!hex(expectedHash)||!timingSafeEqual(Buffer.from(expectedHash,"hex"),createHash("sha256").update(proof).digest()))return "proof-mismatch";
 return "request-valid";
}
export function createIdentityProbe({postgres,read,expectedHash,expiresAt,clock=Date.now,hostedRoute=false}){
 if(!hex(expectedHash)||!Number.isFinite(expiresAt)||typeof read!=="function")throw Error("Invalid probe configuration");
 return async req=>{
  let email,broker;
  try{
   if(probeRequestReason(req,{expectedHash,expiresAt,clock,hostedRoute})!=="request-valid")return response(403);
   const nonce=req.headers.get("x-hag-acceptance-nonce"),proof=req.headers.get("x-hag-acceptance-proof");
   const reader=req.body?.getReader();if(!reader)return response(400);
   let timer,size=0;const chunks=[];
   try{
    const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("timeout")),1000);});
    for(;;){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>32)return response(400);chunks.push(value);}
    if(!/^\s*\{\s*\}\s*$/.test(Buffer.concat(chunks).toString("utf8")))return response(400);
   }finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
   const ca=read("HAG_DATABASE_CA_PEM"),eu=read("HAG_CAMPAIGN_EMAIL_DATABASE_URL"),bu=read("HAG_CAMPAIGN_BROKER_DATABASE_URL");
   if(typeof eu!=="string"||typeof bu!=="string"||eu===bu)return response(503);
   const make=(kind,url)=>createRestrictedCampaignExecutor({mode:"isolated-acceptance",postgres,url,ca,kind,acceptanceOnly:true});
   email=make("email",eu);broker=make("broker",bu);
   const value=async(db,q,args)=>{const r=await db.execute(q,args);if(r?.rows?.length!==1||!Object.hasOwn(r.rows[0],"value"))throw Error("Invalid probe response");return r.rows[0].value;};
   if(await value(email,"select hag_private.email_campaign_identity_probe_redeem($1::uuid,$2) as value",[nonce,proof])!==true)return response(403);
   if(await value(email,"select hag_private.campaign_channel_ready($1) as value",["email"])!==false)return response(503);
   if(await value(broker,"select hag_private.campaign_runtime_broker_read($1::uuid,$2::bigint) as value",[randomUUID(),1])!==null)return response(503);
   if(await value(broker,"select hag_private.email_campaign_identity_probe_complete($1::uuid) as value",[nonce])!==true)return response(503);
   return response(204);
  }catch{return response(503);}
  finally{await Promise.allSettled([email?.close(),broker?.close()]);}
 };
}
