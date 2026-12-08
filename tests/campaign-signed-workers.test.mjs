import assert from "node:assert/strict";
import {createHmac} from "node:crypto";
import {encodeCampaignMime} from "../release/gmail/runtime/campaign-mime-fixture.mjs";
import {createCampaignWorkersFixture,createDisabledCampaignWorkers,campaignWorkerSignature,CAMPAIGN_WORKERS_UNLOCKED} from "../release/gmail/runtime/campaign-signed-workers-fixture.mjs";
import {STATUS_URL} from "../release/gmail/runtime/twilio-status-candidate.mjs";
const id=n=>"00000000-0000-4000-8000-"+String(n).padStart(12,"0");
const keys={email:"0123456789abcdef".repeat(4),sms:"fedcba9876543210".repeat(4)};
const epoch=1795880000,twilio={accountSid:"AC"+"a".repeat(32),serviceSid:"MG"+"b".repeat(32),number:"+18005550123",authToken:"a".repeat(32)},sid="SM"+"c".repeat(32),dest="+12025550123";
let allowed={email:false,sms:false},seen=new Set(),sent=[],finished=[],receipts=[],smsMode="accepted",emailReady=true;
const jobs={email:{ticket:id(1),reviewId:id(2),methodId:id(3),revision:1,channel:"email",destination:"fixture@example.com",subject:"Fixture",body:"Registration"},sms:{ticket:id(4),reviewId:id(5),methodId:id(6),revision:1,channel:"sms",destination:dest,subject:"Unused",body:"Registration"}};
const query=channel=>async(sql,args)=>{
 let value;
 if(sql.includes("campaign_channel_ready")){assert.deepEqual(args,[channel]);value=allowed[channel];}
 else if(sql.includes("campaign_signed_claim")){assert.equal(args[0],channel);if(seen.has(channel+args[1]))value=null;else {seen.add(channel+args[1]);value=jobs[channel];}}
 else if(sql.includes("campaign_email_generation")){assert.equal(channel,"email");assert.deepEqual(args,[]);value=emailReady?1:null;}
 else if(sql.includes("campaign_prepare_email")){assert.equal(channel,"email");assert.deepEqual(args,[jobs.email.ticket,jobs.email.reviewId,1,jobs.email.methodId,jobs.email.destination,1]);value={channel:"email",destination:jobs.email.destination,subject:jobs.email.subject,generation:1,body:jobs.email.body+"\n\nHeartland Athletics Group LLC\nSynthetic test address only, not for delivery\nManage preferences: https://heartlandathleticsgroup.com/preferences/#manage:"+"a".repeat(64)+"\nUnsubscribe: https://heartlandathleticsgroup.com/preferences/#unsubscribe:"+"b".repeat(64)+"\nQuestions: info@heartlandathleticsgroup.com"};}
 else if(sql.includes("campaign_start_rendered")){assert.equal(args[4],channel);assert.equal(args[5],jobs[channel].destination);assert.ok(args[6].includes("Heartland Athletics Group"));assert.equal(args[7],channel==="sms"?null:"Fixture");value=true;}
 else if(sql.includes("campaign_finish_provider")){assert.equal(args[1],channel);finished.push(args);value=true;}
 else throw Error("Unexpected query");
 return {rows:[{value}]};
};
const opts={mode:"isolated-acceptance",keys,queries:{email:query("email"),sms:query("sms"),receipts:async(q,args)=>{assert.match(q,/campaign_receive_receipt/);receipts.push(args);return {rows:[{value:true}]};}},twilio,clock:()=>epoch*1000,
 providerFixtures:{email:async m=>{assert.equal(m.fixtureOnly,true);assert.equal(m.generation,1);const mime=Buffer.from(m.raw,"base64url").toString("utf8");assert.match(mime,/^From: Heartland Athletics Group <no-reply@heartlandathleticsgroup\.com>\r\n/);assert.match(mime,/\r\nTo: fixture@example\.com\r\n/);assert.equal(Buffer.from(mime.split("\r\n\r\n")[1],"base64").toString("utf8"),m.body.replace(/\n/g,"\r\n"));assert.match(m.body,/#manage:[a-f0-9]{64}/);assert.match(m.body,/#unsubscribe:[a-f0-9]{64}/);assert.ok(!m.body.includes("[Verified business mailing address]"));sent.push("email");return {status:200,body:{id:"fixture_gmail_id"}};},sms:async m=>{sent.push("sms");assert.equal(m.body,"Heartland Athletics Group: Registration Reply STOP to opt out. HELP for help.");return smsMode.startsWith("blocked")?{status:400,body:{code:smsMode==="blocked30630"?30630:21610}}:{status:201,body:{sid,account_sid:twilio.accountSid,messaging_service_sid:twilio.serviceSid,to:dest}};}}};
assert.equal(CAMPAIGN_WORKERS_UNLOCKED,false);assert.equal((await createDisabledCampaignWorkers().sms({})).status,503);
assert.throws(()=>createCampaignWorkersFixture({...opts,mode:"production"}));assert.throws(()=>createCampaignWorkersFixture({...opts,keys:{email:keys.email,sms:keys.email}}));
const workers=createCampaignWorkersFixture(opts);
const request=(channel,nonce=id(7),signChannel=channel,stamp=epoch)=>new Request("https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-"+channel,{method:"POST",headers:{"x-hag-timestamp":String(stamp),"x-hag-nonce":nonce,"x-hag-signature":campaignWorkerSignature({channel:signChannel,key:keys[signChannel],epoch:stamp,nonce})}});
assert.equal((await workers.sms(request("sms"))).status,503);assert.equal(sent.length,0);
allowed.sms=true;
assert.equal((await workers.sms(request("sms",id(7),"email"))).status,403);
assert.equal((await workers.sms(request("sms",id(7),"sms",epoch-61))).status,403);
assert.equal((await workers.sms(request("sms"))).status,204);assert.deepEqual(sent,["sms"]);
assert.equal((await workers.sms(request("sms"))).status,204);assert.equal(sent.length,1);
assert.equal((await workers.email(request("email"))).status,503);
allowed.email=true;assert.equal((await workers.email(request("email"))).status,204);assert.deepEqual(sent,["sms","email"]);
assert.deepEqual(finished.map(x=>x.slice(1)),[["sms","accepted",sid],["email","accepted","fixture_gmail_id"]]);
emailReady=false;jobs.email={...jobs.email,ticket:id(10)};assert.equal((await workers.email(request("email",id(11)))).status,204);assert.deepEqual(sent,["sms","email"]);assert.deepEqual(finished.at(-1).slice(1),["email","cancelled",null]);
smsMode="blocked";jobs.sms={...jobs.sms,ticket:id(8)};
assert.equal((await workers.sms(request("sms",id(9)))).status,204);assert.deepEqual(finished.at(-1).slice(1),["sms","provider-blocked",null]);
smsMode="blocked30630";jobs.sms={...jobs.sms,ticket:id(13)};
assert.equal((await workers.sms(request("sms",id(14)))).status,204);
assert.deepEqual(finished.at(-1).slice(1),["sms","provider-blocked",null]);
const p=new URLSearchParams({AccountSid:twilio.accountSid,MessagingServiceSid:twilio.serviceSid,From:twilio.number,To:dest,MessageSid:sid,MessageStatus:"delivered"});
const sig=createHmac("sha1",twilio.authToken).update(STATUS_URL+[...p.keys()].sort().map(k=>k+p.get(k)).join("")).digest("base64");
assert.equal((await workers.smsStatus(new Request(STATUS_URL,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded","x-twilio-signature":sig},body:p}))).status,204);
assert.deepEqual(receipts,[[sid,dest,"delivered",null]]);
console.log("PASS: separate signed campaign routes, replay and cross-channel denial, exact preview binding, typed Gmail/Twilio acceptance, provider block and signed receipt fixture");

const sample={fixtureOnly:true,destination:"fixture@example.com",subject:"🏀 ".repeat(40),body:"Unicode ✓\nhttps://example.com/fixture"};
const decoded=Buffer.from(encodeCampaignMime(sample,id(12)),"base64url").toString("utf8");
const subject=decoded.match(/Subject: ([\s\S]*?)\r\nMessage-ID:/)[1];assert.equal([...subject.matchAll(/=\?UTF-8\?B\?([^?]+)\?=/g)].map(x=>Buffer.from(x[1],"base64").toString("utf8")).join(""),sample.subject);
assert.throws(()=>encodeCampaignMime({...sample,subject:"Hello\r\nBcc: attacker@example.com"},id(12)));assert.throws(()=>encodeCampaignMime({...sample,fixtureOnly:false},id(12)));
console.log("PASS: isolated Gmail MIME Unicode roundtrip, fixed headers and injection rejection");
