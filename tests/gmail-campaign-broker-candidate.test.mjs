import assert from "node:assert/strict";
import {createCredentialVault} from "../previews/subscriptions/server/gmail-backend.mjs";
import {createGmailCampaignBrokerFixture,disabledGmailCampaignBroker,GMAIL_CAMPAIGN_BROKER_UNLOCKED} from "../release/gmail/runtime/gmail-campaign-broker-candidate.mjs";
const ticket="00000000-0000-4000-8000-000000000001",scope="https://www.googleapis.com/auth/gmail.send",generation=7;
const vault=createCredentialVault({key:"0123456789abcdef".repeat(4),version:"v1"});
const encrypted=vault.seal({token:"fixture-refresh-token-123456"},"refresh");
const req={ticket,generation};
let row={ticket,generation,scope,credential:encrypted,key_version:"v1"},reply={access_token:"fixture-access-token-123456",token_type:"Bearer",expires_in:300},requests=0,hang=false;
const opts={mode:"isolated-acceptance",credentialSource:async r=>{assert.deepEqual(r,req);return row;},vaultFor:v=>v==="v1"?vault:null,clientId:"fixture.apps.googleusercontent.com",clientSecret:"fixture-client-secret-123456",timeout:30,fetchFixture:async(url,o)=>{
 requests++;assert.equal(url,"https://oauth2.googleapis.com/token");assert.equal(o.method,"POST");assert.equal(o.redirect,"error");assert.ok(o.signal);
 assert.equal(new URLSearchParams(o.body).get("refresh_token"),"fixture-refresh-token-123456");
 if(hang)return new Promise(()=>{});
 return new Response(JSON.stringify(reply),{status:200});
}};
assert.equal(GMAIL_CAMPAIGN_BROKER_UNLOCKED,false);assert.equal(await disabledGmailCampaignBroker()(req),null);
assert.throws(()=>createGmailCampaignBrokerFixture({...opts,mode:"production"}));
assert.throws(()=>createGmailCampaignBrokerFixture({...opts,fetchFixture:globalThis.fetch}));
const broker=createGmailCampaignBrokerFixture(opts);
assert.deepEqual(await broker(req),{generation,scope,accessToken:reply.access_token,expiresIn:300});
assert.equal(requests,1);
for(const wrong of [{generation:8},{ticket:"00000000-0000-4000-8000-000000000002"},{scope:"https://mail.google.com/"},{key_version:"v2"},{credential:encrypted+"x"}]){
 const original=row;row={...row,...wrong};assert.equal(await broker(req),null);row=original;
}
assert.equal(requests,1);
for(const wrong of [{scope:"https://mail.google.com/"},{refresh_token:"fixture-rotation-token"},{expires_in:0}]){
 const original=reply;reply={...reply,...wrong};assert.equal(await broker(req),null);reply=original;
}
hang=true;assert.equal(await broker(req),null);assert.equal(requests,5);
console.log("PASS: ticket-bound encrypted Gmail grant broker, wrong generation/scope/key denial, unexpected rotation rejection, deadline, no refresh-token output");
