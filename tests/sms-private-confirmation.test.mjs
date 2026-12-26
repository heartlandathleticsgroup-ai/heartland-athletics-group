import test from "node:test";
import assert from "node:assert/strict";
import {randomUUID} from "node:crypto";
import {confirmOwner} from "../release/sms/isolated-release/private-confirmation.mjs";
import {createOperationalProvider,OUTBOUND_NAMES} from "../release/sms/isolated-release/operational-provider-candidate.mjs";
import {TWILIO_PROFILE as profile,REGISTERED_CONFIRMATION} from "../release/sms/isolated-release/twilio-profile-candidate.mjs";
function fixture(change={},failure=""){
 const g={ticket:randomUUID(),destination:"+12175550123",revision:2};
 let used=false,now=0,posts=0,settled;
 const sid="SM"+"a".repeat(32),accountSid="AC"+"a".repeat(32);
 const config={accountSid,number:profile.number,serviceSid:profile.serviceSid,apiKeySid:"SK"+"a".repeat(32),apiSecret:"b".repeat(32)};
 const provider=createOperationalProvider({mode:"isolated-acceptance",
   read:key=>config[Object.keys(OUTBOUND_NAMES).find(k=>OUTBOUND_NAMES[k]===key)],
   transport:async (_,opts)=>{
     posts++;
     const form=new URLSearchParams(opts.body);
     assert.equal(form.get("To"),g.destination);
     assert.equal(form.get("Body"),REGISTERED_CONFIRMATION);
     if(failure==="lost")throw Error();
     if(failure==="stop")return Response.json({code:21610},{status:400});
     return Response.json({sid,account_sid:accountSid,from:profile.number,to:g.destination,
       messaging_service_sid:profile.serviceSid},{status:201});
   }});
 const deps={clock:()=>now,wall:()=>now,provider,
   claimOnce:async a=>{if(used)return null;used=true;return {...g,...a};},
   preflight:async t=>{
     if(failure==="expired")now=6000;
     const {createHash}=await import("node:crypto");
     return {...g,ticket:t,digest:createHash("sha256").update(REGISTERED_CONFIRMATION).digest("hex"),
       activeConsent:true,ownerVerified:true,unsuppressed:true,usLocalWindow:true,publicClosed:true,
       campaignsClosed:true,grantCurrent:true,reserved:true,totalMicros:100000,remainingMs:10000,...change};
   },settle:async(t,r)=>{assert.equal(t,g.ticket);settled=r;return failure!=="settle";}};
 return {run:()=>confirmOwner(deps),posts:()=>posts,result:()=>settled};
}
test("one submission from eight callers, accepted only",async()=>{
 const f=fixture();
 const results=await Promise.all(Array.from({length:8},f.run));
 assert.equal(results.filter(r=>r==="accepted").length,1);
 assert.equal(f.posts(),1);
});
for(const [k,v] of Object.entries({unsuppressed:false,ownerVerified:false,activeConsent:false,
 usLocalWindow:false,publicClosed:false,campaignsClosed:false,grantCurrent:false,reserved:false,
 totalMicros:100001,remainingMs:4999,digest:"wrong",destination:"+12175550124",revision:3,ticket:randomUUID()}))
 test("hold "+k,async()=>{const f=fixture({[k]:v});await f.run();assert.equal(f.posts(),0);});
for(const [mode,expected] of Object.entries({expired:"held",lost:"review",stop:"provider-blocked",settle:"review"}))
 test(mode,async()=>{const f=fixture({},mode);assert.equal(await f.run(),expected);await f.run();assert.equal(f.posts(),mode==="expired"?0:1);});
