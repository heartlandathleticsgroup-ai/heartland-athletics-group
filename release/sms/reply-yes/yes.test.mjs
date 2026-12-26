import assert from "node:assert/strict";
import {createHash,createHmac} from "node:crypto";
import {nativeOutboundWorker} from "./fixed-rpc-runtime-candidate.mjs";
import {createAuthenticatedWebhook,INBOUND_URL} from "./webhook-candidate.mjs";
const accountSid="AC"+"a".repeat(32),authToken="b".repeat(32),number="+18339470815",destination="+12175550123";
for(const [Body,opt,expected] of [[" yes ",null,"yes"],["YES","START","yes"],["YES","STOP","stop"],["YES","HELP","help"],["START",null,"start"],["STOP",null,"stop"],["YES please",null,"review"],["YES",null,null]]){
 let kind=null;
 const h=createAuthenticatedWebhook({accountSid,authToken,number,serviceSid:"MG"+"b".repeat(32),receiptQuery:()=>{},inboundQuery:(_,args)=>{kind=args[2];return {rows:[{value:true}]}}});
 const v={AccountSid:accountSid,Body,From:destination,To:number,MessageSid:"SM"+"c".repeat(32),NumMedia:"0"};
 if(opt)v.OptOutType=opt;
 const sig=createHmac("sha1",authToken).update(INBOUND_URL+Object.keys(v).sort().map(k=>k+v[k]).join("")).digest("base64");
 const result=await h.inbound(new Request(INBOUND_URL,{method:"POST",body:new URLSearchParams(v),headers:{"x-twilio-signature":expected?sig:"invalid"}}));
 assert.equal(result.status,expected?200:403);assert.equal(kind,expected);
}
const body="Heartland Athletics Group: Reply YES to confirm recurring marketing texts. Msg frequency varies. Msg & data rates may apply. STOP to cancel. HELP for help.";
assert.ok(body.length<=160&&/^[a-zA-Z0-9 .,:&]+$/.test(body));
for(const fault of ["none","expired","wrong-phone","wrong-template"]){
 let sends=0;
 const j={ticket:"aaaa0000-1111-4222-8333-444444444444",lane:"prompt",destination};
 const rpc=async op=>op==="ack-initial-take"?j:op==="ack-initial-preflight"?{...j,destination:fault==="wrong-phone"?"+12175550124":destination,digest:createHash("sha256").update(fault==="wrong-template"?"bad":body).digest("hex"),remainingMs:fault==="expired"?0:30000}:true;
 const worker=nativeOutboundWorker({mode:"isolated-acceptance",lane:"ack",rpc,provider:{send(m){assert.equal(m.body,body);assert.ok(m.guard());assert.ok(!m.guard());sends++;return {outcome:"accepted",receipt:"SM"+"e".repeat(32),errorCode:null}}}});
 await worker(new Request(INBOUND_URL.replace("hag-twilio-inbound","hag-sms-ack-worker"),{method:"POST",headers:{"Content-Type":"application/json"},body:"{}"}));
 assert.equal(sends,fault==="none"?1:0);
}
console.log("PASS signed replies, keyword precedence and bounded prompt delivery");