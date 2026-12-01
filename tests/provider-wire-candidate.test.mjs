import assert from "node:assert/strict";
import {createProviderWireFixture,disabledProviderAdapters,PROVIDER_RUNTIME_UNLOCKED} from "../release/gmail/runtime/provider-wire-candidate.mjs";
import {encodeCampaignMime} from "../release/gmail/runtime/campaign-mime-fixture.mjs";
const twilio={accountSid:"AC"+"a".repeat(32),serviceSid:"MG"+"b".repeat(32),apiKeySid:"SK"+"c".repeat(32),apiSecret:"d".repeat(32)};
const dest="+12025550123",sid="SM"+"e".repeat(32),scope="https://www.googleapis.com/auth/gmail.send";
const ticket="00000000-0000-4000-8000-000000000001";
const mail={ticket,channel:"email",fixtureOnly:true,generation:3,destination:"fixture@example.com",subject:"Fixture",body:"Fixture body only"};
mail.raw=encodeCampaignMime(mail,"00000000-0000-4000-8000-000000000001");
const sms={ticket,channel:"sms",destination:dest,body:"Heartland Athletics Group: Fixture Reply STOP to opt out. HELP for help."};
let calls=[],brokerCalls=0,emailReady=true,smsReady=true,tokenScope=scope,tokenGeneration=3,behavior="normal";
const fetchFixture=async(url,o)=>{
 calls.push(url);assert.equal(o.method,"POST");assert.equal(o.redirect,"error");assert.equal(o.credentials,"omit");assert.equal(o.cache,"no-store");assert.ok(o.signal);
 if(behavior==="timeout")return new Promise(()=>{});
 if(behavior==="large")return new Response("x".repeat(33000),{status:200});
 if(behavior==="redirect")return new Response(null,{status:302,headers:{location:"https://example.invalid"}});
 if(url.includes("gmail.googleapis.com")){
  assert.deepEqual(JSON.parse(o.body),{raw:mail.raw});assert.equal(o.headers.Authorization,"Bearer synthetic_access_token_123456");
  return new Response(JSON.stringify({id:"fixture_gmail",extra:"not returned"}),{status:200});
 }
 assert.equal(url,"https://api.twilio.com/2010-04-01/Accounts/"+twilio.accountSid+"/Messages.json");
 assert.deepEqual(Object.fromEntries(new URLSearchParams(o.body)),{To:dest,MessagingServiceSid:twilio.serviceSid,Body:sms.body,StatusCallback:"https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-twilio-status"});
 if(behavior==="blocked")return new Response(JSON.stringify({code:21610,message:"not returned"}),{status:400});
 return new Response(JSON.stringify({sid,account_sid:twilio.accountSid,messaging_service_sid:twilio.serviceSid,to:behavior==="mismatch"?"+12025550124":dest}),{status:201});
};
const opts={mode:"isolated-acceptance",fetchFixture,twilio,timeout:25,tokenBroker:async request=>{brokerCalls++;assert.deepEqual(request,{ticket,generation:3});return {generation:tokenGeneration,scope:tokenScope,accessToken:"synthetic_access_token_123456",expiresIn:300};},finalEmailCheck:async()=>emailReady,finalSmsCheck:async()=>smsReady};
assert.equal(PROVIDER_RUNTIME_UNLOCKED,false);
assert.deepEqual(await disabledProviderAdapters().email(mail),{status:0,body:null});
assert.throws(()=>createProviderWireFixture({...opts,mode:"production"}));
assert.throws(()=>createProviderWireFixture({...opts,fetchFixture:globalThis.fetch}));
const a=createProviderWireFixture(opts);
emailReady=false;assert.equal((await a.email(mail)).status,0);assert.equal(calls.length,0);
emailReady=true;tokenScope="https://mail.google.com/";assert.equal((await a.email(mail)).status,0);assert.equal(calls.length,0);
tokenScope=scope;tokenGeneration=4;assert.equal((await a.email(mail)).status,0);assert.equal(calls.length,0);
tokenGeneration=3;assert.deepEqual(await a.email(mail),{status:200,body:{id:"fixture_gmail"}});assert.equal(calls.length,1);
smsReady=false;assert.equal((await a.sms(sms)).status,0);assert.equal(calls.length,1);
smsReady=true;assert.equal((await a.sms({...sms,body:"arbitrary"})).status,0);assert.equal(calls.length,1);
assert.equal((await a.sms(sms)).status,201);assert.equal(calls.length,2);
behavior="blocked";assert.deepEqual(await a.sms(sms),{status:400,body:{code:21610}});
behavior="mismatch";assert.equal((await a.sms(sms)).status,0);
for(const bad of ["large","redirect","timeout"]){behavior=bad;const before=calls.length;assert.equal((await a.email(mail)).status,0);assert.equal(calls.length,before+1);}
console.log("PASS: disabled provider wire contracts, send-only generation and final gate checks, canonical requests, bounded response, timeout, redirect and no retry");
