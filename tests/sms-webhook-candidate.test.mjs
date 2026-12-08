import assert from "node:assert/strict";
import {createHmac} from "node:crypto";
import {createSmsBackendFixture,INBOUND_URL,STATUS_URL,SMS_BACKEND_RELEASE_UNLOCKED} from "../release/sms/webhook-candidate.mjs";
import {validateExactForm} from "../release/gmail/runtime/twilio-signature.mjs";
const cfg={mode:"isolated-acceptance",accountSid:"AC"+"a".repeat(32),serviceSid:"MG"+"b".repeat(32),number:"+18005550123",authToken:"a".repeat(32)};
const dest="+12025550123",sid="SM"+"c".repeat(32),code="1234567890abcdef12345678";
const calls=[];let allow=true,fail=false;
const db=(kind)=>async(sql,args)=>{calls.push({kind,sql,args});if(fail)throw Error("synthetic database failure");return {rows:[{value:allow}]};};
const opts={...cfg,inboundQuery:db("inbound"),receiptQuery:db("receipt")};
const h=createSmsBackendFixture(opts);
assert.equal(SMS_BACKEND_RELEASE_UNLOCKED,false);
assert.throws(()=>createSmsBackendFixture({...opts,mode:"production"}));
assert.throws(()=>createSmsBackendFixture({...opts,inboundQuery:opts.receiptQuery}));
const p=(body,extra={})=>new URLSearchParams({AccountSid:cfg.accountSid,MessagingServiceSid:cfg.serviceSid,From:dest,To:cfg.number,MessageSid:sid,Body:body,NumMedia:"0",...extra});
const status=(state,extra={})=>new URLSearchParams({AccountSid:cfg.accountSid,MessagingServiceSid:cfg.serviceSid,From:cfg.number,To:dest,MessageSid:sid,MessageStatus:state,...extra});
function sig(url,params){return createHmac("sha1",cfg.authToken).update(url+[...params.keys()].sort().map(k=>k+params.get(k)).join("")).digest("base64")}
function req(url,params,extra={},signed=url){return new Request(url,{method:"POST",body:params.toString(),headers:{"Content-Type":"application/x-www-form-urlencoded","X-Twilio-Signature":sig(signed,params),...extra}})}
let n=0;
for(const [body,extra,kind,expectedCode] of [["JOIN "+code,{},"join",code],[" join "+code.toUpperCase()+" ",{},"join",code],["STOP",{},"stop",null],[" unsubscribe ",{},"stop",null],["START",{},"start",null],["UNSTOP",{},"start",null],["HELP",{},"help",null],["INFO",{},"help",null],["JOIN "+code,{OptOutType:"STOP"},"stop",null],["STOP",{OptOutType:"START"},"stop",null],["please stop texting me",{},"review",null],["JOIN broken",{},"review",null],["YES",{},"review",null],["YES",{OptOutType:"START"},"review",null],["CANCEL",{},"stop",null],["REVOKE",{},"stop",null],["OPTOUT",{},"stop",null],["STOPALL",{},"stop",null],["END",{},"stop",null],["QUIT",{},"stop",null],["JOIN "+code,{NumMedia:"1"},"review",null],["unknown",{OptOutType:"FUTURE"},"review",null]]){
 const r=await h.inbound(req(INBOUND_URL,p(body,extra)));assert.equal(r.status,200);assert.match(await r.text(),/<Response\/>/);assert.equal(calls.length,++n);
 assert.equal(calls.at(-1).kind,"inbound");assert.match(calls.at(-1).sql,/sms_inbound_event\(\$1,\$2,\$3,\$4,\$5\)/);
 assert.deepEqual(calls.at(-1).args.slice(0,4),[sid,dest,kind,expectedCode]);
 if(kind==="review")assert.ok(!calls.at(-1).args[4].includes(code));
}
for(const [params,headers,url,signed,expected] of [[p("STOP"),{"X-Twilio-Signature":"x"},INBOUND_URL,INBOUND_URL,403],[p("STOP",{AccountSid:"AC"+"f".repeat(32)}),{},INBOUND_URL,INBOUND_URL,403],[p("STOP",{MessagingServiceSid:"MG"+"f".repeat(32)}),{},INBOUND_URL,INBOUND_URL,403],[p("STOP",{To:"+18005550124"}),{},INBOUND_URL,INBOUND_URL,403],[p("STOP",{From:"anonymous"}),{},INBOUND_URL,INBOUND_URL,403],[p("STOP"),{},INBOUND_URL+"?x=1",INBOUND_URL+"?x=1",403],[p("STOP"),{},INBOUND_URL,STATUS_URL,403],[p("STOP"),{Origin:"https://example.invalid"},INBOUND_URL,INBOUND_URL,403],[p("STOP"),{"Content-Type":"application/json"},INBOUND_URL,INBOUND_URL,400],[p("x".repeat(17000)),{},INBOUND_URL,INBOUND_URL,400],[p("STOP",{NumMedia:"-1"}),{},INBOUND_URL,INBOUND_URL,400]]){
 assert.equal((await h.inbound(req(url,params,headers,signed))).status,expected);
 assert.equal(calls.length,n);
}
const dupe=p("STOP");dupe.append("Body","START");assert.equal((await h.inbound(req(INBOUND_URL,dupe))).status,400);assert.equal(calls.length,n);
assert.equal((await h.inbound(new Request(INBOUND_URL,{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:"Body=%FF"}))).status,400);
for(const state of ["queued","sent","delivered","undelivered","failed","canceled"]){
 const extra=state==="failed"?{ErrorCode:"21610"}:{};
 assert.equal((await h.status(req(STATUS_URL,status(state,extra)))).status,204);
 assert.deepEqual(calls.at(-1).args,[sid,dest,state,extra.ErrorCode??null]);assert.match(calls.at(-1).sql,/sms_webhook_receipt/);n++;
}
assert.equal((await h.status(req(STATUS_URL,status("nonsense")))).status,400);
assert.equal((await h.status(req(STATUS_URL,status("failed",{ErrorCode:"abc"})))).status,400);
assert.equal((await h.status(req(STATUS_URL,status("sent",{From:dest})))).status,403);
assert.equal(calls.length,n);
allow=false;assert.equal((await h.status(req(STATUS_URL,status("delivered")))).status,503);
assert.equal((await h.inbound(req(INBOUND_URL,p("STOP")))).status,503);
fail=true;assert.equal((await h.inbound(req(INBOUND_URL,p("STOP")))).status,503);
assert.equal((await h.status(req(STATUS_URL,status("failed")))).status,503);
// Official documented Twilio example, independent of the adapter test signer.
const vector=new URLSearchParams({CallSid:"CA1234567890ABCDE",Caller:"+14158675310",Digits:"1234",From:"+14158675310",To:"+18005551212"});
assert.equal(validateExactForm({url:"https://example.com/myapp.php?foo=1&bar=2",params:vector,authToken:"12345",signature:"L/OH5YylLD5NRKLltdqwSvS0BnU="}),true);
console.log("PASS: isolated webhook authentication, strict routing, JOIN/STOP/START/HELP/review, no inline replies, status callback and database failure denial");

const withoutService=p("STOP");withoutService.delete("MessagingServiceSid");allow=true;fail=false;
assert.equal((await h.inbound(req(INBOUND_URL,withoutService))).status,200);
assert.equal(calls.at(-1).args[2],"stop");
const noServiceReceipt=status("delivered");noServiceReceipt.delete("MessagingServiceSid");
assert.equal((await h.status(req(STATUS_URL,noServiceReceipt))).status,204);
