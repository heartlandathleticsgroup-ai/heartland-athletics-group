import {handler} from "../private-edge/handler.mjs";
import {TWILIO_PROFILE as profile,REGISTERED_CONFIRMATION as body} from "../private-edge/twilio-profile-candidate.mjs";
import {OUTBOUND_NAMES} from "../private-edge/operational-provider-candidate.mjs";
import assert from "node:assert/strict";
import {createHash,randomUUID} from "node:crypto";
const config={accountSid:"AC"+"a".repeat(32),number:profile.number,serviceSid:profile.serviceSid,apiKeySid:"SK"+"a".repeat(32),apiSecret:"b".repeat(32)};
const read=k=>config[Object.keys(OUTBOUND_NAMES).find(x=>OUTBOUND_NAMES[x]===k)];
const grant={destination:"+12175550123",revision:3,ticket:randomUUID()};
const proof={...grant,digest:createHash("sha256").update(body).digest("hex"),activeConsent:true,ownerVerified:true,unsuppressed:true,usLocalWindow:true,publicClosed:true,campaignsClosed:true,grantCurrent:true,reserved:true,totalMicros:100000,remainingMs:12000};
let claims=0,posts=0,prior=null,delivery="sent",denied=true;
const fake=async(url,opt)=>{
 if(url.includes("/rpc/")){
  if(denied)return Response.json({},{status:403});
  const p=JSON.parse(opt.body);
  if(p.p_op==="claim")return Response.json(claims++?null:grant);
  if(p.p_op==="lookup")return Response.json(prior);
  assert.equal(p.p_ticket,grant.ticket);
  if(p.p_op==="preflight")return Response.json(proof);
  assert.equal(p.p_op,"finish");
  prior={state:p.p_outcome,sid:p.p_sid,destination:grant.destination};
  return Response.json(true);
 }
 assert.equal(new URL(url).hostname,"api.twilio.com");
 if(opt.method==="POST"){
  posts++;
  assert.equal(new URLSearchParams(opt.body).get("Body"),body);
 }
 return Response.json({status:delivery,sid:"SM"+"a".repeat(32),account_sid:config.accountSid,messaging_service_sid:profile.serviceSid,from:profile.number,to:grant.destination},{status:opt.method==="POST"?201:200});
};
const serve=handler(read,fake,"isolated-acceptance");
async function run(action,origin="https://heartlandathleticsgroup.com"){
 const res=await serve(new Request("https://test.invalid",{method:"POST",headers:{origin,authorization:"Bearer a.b.c","content-type":"application/json"},body:JSON.stringify({action})}));
 return res.status===200?(await res.json()).state:res.status;
}
assert.equal(await run("send"),403);
denied=false;
assert.equal(await run("send","https://test.invalid"),403);
assert.equal(await run("other"),400);
assert.equal(await run("status"),"ready");
assert.equal(posts,0);
assert.equal(await run("send"),"accepted");
assert.equal(await run("send"),"pending");
delivery="delivered";
assert.equal(await run("status"),"delivered");
prior.state="delivered";assert.equal(await run("status"),"delivered");
prior.state="review";assert.equal(await run("status"),"review");
assert.equal(posts,1);
console.log("PASS denied, origin, invalid, ready, accepted, duplicate, delivered and one POST");
