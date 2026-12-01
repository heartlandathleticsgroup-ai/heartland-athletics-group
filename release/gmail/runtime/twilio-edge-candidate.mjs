import {communicationsMode} from "./communications-mode.mjs";
// Review-only Edge composition. No Deno.serve, deployed entrypoint, real credentials,
// network transport or database login. The disabled handler never reads request bodies.
import {createTwilioInboundFixture,TWILIO_INBOUND} from "./twilio-webhook.mjs";
import {createStatusFixture,STATUS_URL} from "./twilio-status-candidate.mjs";
import {smsInboundAdapter,smsReceiptAdapter} from "./twilio-postgres-candidate.mjs";
const routes=Object.freeze({inbound:TWILIO_INBOUND,status:STATUS_URL});
export const SMS_EDGE_UNLOCKED=false;
const unavailable=()=>new Response(null,{status:503,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
const forbidden=()=>new Response(null,{status:403,headers:{"Cache-Control":"no-store"}});
// The future deployed handler must independently prove the gateway route mapping.
// Never use forwarded host, forwarded protocol, or caller supplied query parameters
// to construct the URL used for Twilio signature verification.
export function canonicalSmsRequest(req,kind){
 if(!Object.hasOwn(routes,kind))throw Error("Invalid route");
 const target=new URL(routes[kind]),u=new URL(req.url);
 const short=target.pathname.replace("/functions/v1","");
 if(u.search||u.hash||u.username||u.password||req.method!=="POST"||req.headers.has("origin")||(u.pathname!==target.pathname&&u.pathname!==short))throw Error("Invalid request");
 if(u.pathname===target.pathname&&u.origin!==target.origin)throw Error("Unexpected public host");
 // Short route represents gateway-internal forwarding. Never accept an alternate
 // public path or append query strings. The canonical signature still must match.
 if(!req.body)throw Error("Missing form");
 return new Request(target.href,{method:"POST",headers:req.headers,body:req.body,duplex:"half"});
}
export function disabledSmsEdgeHandler(kind){
 if(!Object.hasOwn(routes,kind))throw Error("Invalid route");
 return async()=>unavailable();
}
// Test-only composition with distinct injected role executors; no external calls.
// SQL enrollment wrapper remains authoritative even if fixture readiness is true.
export function createSmsEdgeFixture({mode,accountSid,serviceSid,number,authToken,inboundQuery,receiptQuery,joinReady=async()=>false}){
 if(!communicationsMode(mode)||typeof inboundQuery!=="function"||typeof receiptQuery!=="function"||inboundQuery===receiptQuery||typeof joinReady!=="function")throw Error("Distinct isolated executors required");
 const inbound=smsInboundAdapter(inboundQuery),receipt=smsReceiptAdapter(receiptQuery);
 const config={mode,accountSid,serviceSid,number,authToken};
 const handlers={
  inbound:createTwilioInboundFixture({...config,record:inbound.record,ready:joinReady}),
  status:createStatusFixture({...config,record:receipt.record})
 };
 return Object.freeze({
  inbound:async req=>{let r;try{r=canonicalSmsRequest(req,"inbound");}catch{return forbidden();}return handlers.inbound(r);},
  status:async req=>{let r;try{r=canonicalSmsRequest(req,"status");}catch{return forbidden();}return handlers.status(r);}
 });
}
