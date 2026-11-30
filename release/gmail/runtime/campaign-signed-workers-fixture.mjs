import {communicationsMode} from "./communications-mode.mjs";
// Isolated signed campaign workers: fixed channel, fixed queries, no real transport.
import {createHmac,timingSafeEqual} from "node:crypto";
import {Buffer} from "node:buffer";
import {encodeCampaignMime} from "./campaign-mime-fixture.mjs";
import {createCampaignDeliveryFixture} from "./campaign-delivery-fixture.mjs";
import {createStatusFixture} from "./twilio-status-candidate.mjs";
const URLS=Object.freeze({email:"https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email",sms:"https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-sms"});
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/.test(x);
const keyOk=x=>typeof x==="string"&&/^[a-f0-9]{64}$/.test(x)&&new Set(x).size>=8;
export const CAMPAIGN_WORKERS_UNLOCKED=false;
export function campaignWorkerSignature({channel,key,epoch,nonce}){
 if(!Object.hasOwn(URLS,channel)||!keyOk(key)||!Number.isSafeInteger(epoch)||!uuid(nonce))throw Error("Invalid worker proof");
 return createHmac("sha256",Buffer.from(key,"hex")).update("hag-campaign-"+channel+"-v1\nPOST\n"+URLS[channel]+"\n"+epoch+"\n"+nonce).digest("hex");
}
const res=status=>new Response(null,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
const scalar=async(query,sql,args)=>{
 const r=await query(sql,args);if(r?.rows?.length!==1||!Object.hasOwn(r.rows[0],"value"))throw Error("Unexpected campaign response");return r.rows[0].value;
};
export function createCampaignWorkersFixture({mode,keys,queries,providerFixtures,twilio,clock=Date.now,emailOnly=false,oneClickMode:clickMode}){
 const only=emailOnly===true;
 const deps=only?[queries?.email,providerFixtures?.email]:[queries?.email,queries?.sms,queries?.receipts,providerFixtures?.email,providerFixtures?.sms];
 if(!communicationsMode(mode)||!keyOk(keys?.email)||deps.some(x=>typeof x!=="function"||x===globalThis.fetch)||(!only&&(!keyOk(keys?.sms)||keys.email===keys.sms||new Set([queries.email,queries.sms,queries.receipts]).size!==3)))throw Error("Campaign workers disabled");
 const handlers={};
 for(const channel of only?["email"]:["email","sms"]){
  const query=queries[channel],call=(sql,args)=>scalar(query,sql,args);
  let busy=false;
  handlers[channel]=async req=>{
   try{
    if(req.url!==URLS[channel]||req.method!=="POST"||req.body!==null||req.headers.has("origin")||req.headers.has("content-encoding"))return res(403);
    const stamp=req.headers.get("x-hag-timestamp"),nonce=req.headers.get("x-hag-nonce"),sig=req.headers.get("x-hag-signature");
    if(!/^\d{10}$/.test(stamp||"")||!uuid(nonce)||!/^[a-f0-9]{64}$/.test(sig||""))return res(403);
    const epoch=Number(stamp),now=Math.floor(clock()/1000);
    if(epoch>now+5||now-epoch>60||!timingSafeEqual(Buffer.from(sig,"hex"),Buffer.from(campaignWorkerSignature({channel,key:keys[channel],epoch,nonce}),"hex")))return res(403);
    if(busy)return res(429);busy=true;
    try{
     let preparedEmail=null,startedTicket=null;
     const run=createCampaignDeliveryFixture({mode,
      ready:()=>call("select hag_private.campaign_channel_ready($1) as value",[channel]),
      claim:async()=>{const j=await call("select hag_private.campaign_signed_claim($1,$2::uuid,$3::bigint) as value",[channel,nonce,epoch]);if(j!==null&&j?.channel!==channel)throw Error("Cross-channel claim");return j;},
      start:async x=>{
       startedTicket=x.ticket;
       if(channel==="sms")return call("select hag_private.campaign_start_rendered($1::uuid,$2::uuid,$3::bigint,$4::uuid,$5,$6,$7,$8) as value",[x.ticket,x.reviewId,x.revision,x.methodId,channel,x.message.destination,x.message.body,null]);
       const generation=await call("select hag_private.campaign_email_generation() as value",[]);
       if(!Number.isSafeInteger(generation)||generation<0)return false;
       const v=await call("select hag_private.campaign_prepare_email($1::uuid,$2::uuid,$3::bigint,$4::uuid,$5,$6::bigint) as value",[x.ticket,x.reviewId,x.revision,x.methodId,x.message.destination,generation]);
       if(v===null)return false;
       const previewSuffix="\n\nHeartland Athletics Group\n[Verified business mailing address]\n[Manage preferences] | [Unsubscribe]";
       if(!x.message.body.endsWith(previewSuffix))throw Error("Preview mismatch");
       const prefix=x.message.body.slice(0,-previewSuffix.length);
       if(v?.channel!=="email"||v.destination!==x.message.destination||v.subject!==x.message.subject||v.generation!==generation||typeof v.body!=="string"||!v.body.startsWith(prefix+"\n\nHeartland Athletics Group LLC\n")||!/\nManage preferences: https:\/\/heartlandathleticsgroup\.com\/preferences\/#manage:[0-9a-f]{64}\n/.test(v.body)||!/\nUnsubscribe: https:\/\/heartlandathleticsgroup\.com\/preferences\/#unsubscribe:[0-9a-f]{64}\n/.test(v.body)||v.body.includes("[Verified business mailing address]"))throw Error("Prepared email mismatch");
       const prepared={ticket:x.ticket,channel:"email",destination:v.destination,subject:v.subject,body:v.body,generation:v.generation,fixtureOnly:true,...(clickMode===undefined?{}:{oneClickMode:clickMode})};
       preparedEmail=Object.freeze({...prepared,raw:encodeCampaignMime(prepared,x.ticket)});
       return true;
      },
      finish:(ticket,outcome,receipt)=>call("select hag_private.campaign_finish_provider($1::uuid,$2,$3,$4) as value",[ticket,channel,outcome,receipt]),
      deliverFixture:async message=>{
       if(channel==="email"&&preparedEmail===null)throw Error("Email preparation required");
       const r=await providerFixtures[channel](channel==="email"?preparedEmail:Object.freeze({...message,ticket:startedTicket}));
       // Injected response objects only. No fetch, token, credential or real endpoint.
       if(channel==="email"&&r?.status===200&&/^[A-Za-z0-9_-]{1,128}$/.test(r.body?.id||""))return {accepted:true,receipt:r.body.id};
       if(channel==="sms"&&r?.status===201&&/^SM[0-9A-Fa-f]{32}$/.test(r.body?.sid||"")&&r.body.account_sid===twilio.accountSid&&r.body.messaging_service_sid===twilio.serviceSid&&r.body.to===message.destination)return {accepted:true,receipt:r.body.sid};
       if(channel==="sms"&&r?.status===400&&r.body?.code===21610)return {accepted:false,providerBlocked:true};
       return {accepted:false};
      }});
     const outcome=await run();return res(outcome==="disabled"||outcome==="held"?503:204);
    }finally{busy=false;}
   }catch{return res(503);}
  };
 }
 if(only)return Object.freeze({email:handlers.email,sms:async()=>res(503),smsStatus:async()=>res(503)});
 const smsStatus=createStatusFixture({mode,...twilio,record:e=>scalar(queries.receipts,"select hag_private.campaign_receive_receipt($1,$2,$3,$4) as value",[e.messageSid,e.destination,e.status,e.errorCode])});
 return Object.freeze({...handlers,smsStatus});
}
export function createDisabledCampaignWorkers(){return Object.freeze({email:async()=>res(503),sms:async()=>res(503),smsStatus:async()=>res(503)});}
