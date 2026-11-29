import {communicationsMode} from "./communications-mode.mjs";
// Functional composition candidate, never wired into the hosted v1 placeholders.
// Source lock is independent of environment variables. No live provider transport.
import {createSmsExecutor} from "./twilio-driver-candidate.mjs";
import {createSmsEdgeFixture,disabledSmsEdgeHandler} from "./twilio-edge-candidate.mjs";
import {smsIntakeAdapter,smsDispatchAdapter} from "./twilio-postgres-candidate.mjs";
import {createTwilioJoinFixture} from "./twilio-join.mjs";
import {createTwilioAckFixture} from "./twilio-send-candidate.mjs";
import {createSmsWorkerFixture} from "./twilio-worker-candidate.mjs";
export const SMS_RUNTIME_UNLOCKED=false;
const unavailable=()=>new Response(null,{status:503,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
export function createHostedSmsRuntime(){
 // Never initialize a driver, read environment, or permit an outbound request.
 return Object.freeze({inbound:disabledSmsEdgeHandler("inbound"),status:disabledSmsEdgeHandler("status"),join:async()=>unavailable(),ack:async()=>"disabled",worker:async()=>unavailable(),close:async()=>{}});
}
// Test-only acceptance composition. No deployed intake or scheduler route.
// Use independently scoped executors; callbacks may record opt-outs with JOIN
// and dispatch paused. A production deployment requires a separate review.
export function createSmsRuntimeFixture({mode,config,postgres,fetchFixture}){
 if(!communicationsMode(mode)||config?.runtime!==mode)throw Error("SMS runtime disabled");
 const identities=["intake","inbound","receipts","dispatch"];
 if(typeof postgres!=="function"||typeof fetchFixture!=="function"||fetchFixture===globalThis.fetch)throw Error("Isolated test dependencies required");
 const urls=identities.map(k=>config.database?.[k]);
 if(urls.some(v=>typeof v!=="string")||new Set(urls).size!==4)throw Error("Separate SMS identities required");
 const ex=Object.fromEntries(identities.map(k=>[k,createSmsExecutor({postgres,url:config.database[k],ca:config.ca,kind:k})]));
 const common={mode,accountSid:config.accountSid,serviceSid:config.serviceSid,number:config.number,authToken:config.authToken};
 const intake=smsIntakeAdapter(ex.intake.execute),dispatch=smsDispatchAdapter(ex.dispatch.execute);
 const edge=createSmsEdgeFixture({...common,inboundQuery:ex.inbound.execute,receiptQuery:ex.receipts.execute,joinReady:async()=>config.enrollment===true});
 const join=createTwilioJoinFixture({mode,number:config.number,joinKey:config.joinKey,ready:async()=>config.enrollment===true,stage:intake.stage});
 const run=(nonce,epoch)=>createTwilioAckFixture({...common,apiKeySid:config.apiKeySid,apiSecret:config.apiSecret,fetchFixture,ready:async()=>config.dispatch===true,claim:()=>dispatch.claim(nonce,epoch),start:dispatch.start,finish:dispatch.finish})();
 const worker=createSmsWorkerFixture({mode,key:config.workerKey,ready:async()=>config.dispatch===true,run});
 return Object.freeze({...edge,join,ack:async()=>"disabled",worker,close:async()=>{await Promise.allSettled(Object.values(ex).map(v=>v.close()));}});
}
