import assert from "node:assert/strict";
import {Buffer} from "node:buffer";
import {createCredentialVault} from "../release/gmail/runtime/backend.mjs";
import {createFunctionalCampaignFixture,createHostedCampaignRuntime} from "../release/gmail/runtime/functional-campaign-runtime-candidate.mjs";
import {nativeCampaignWake} from "../release/gmail/runtime/campaign-native-wake.mjs";
import {CAMPAIGN_PUBLIC_URL,CAMPAIGN_HOSTED_URL} from "../release/gmail/runtime/campaign-route.mjs";
import {campaignWorkerSignature} from "../release/gmail/runtime/campaign-signed-workers-fixture.mjs";
const id=n=>"00000000-0000-4000-8000-"+String(n).padStart(12,"0"),key="0123456789abcdef".repeat(4),epoch=1796153400,scope="https://www.googleapis.com/auth/gmail.send";
const ticket=id(1),reviewId=id(2),methodId=id(3),subject="H.A.G. updates",body="Registration is open.",destination="fixture@example.com";
const preparedBody=body+"\n\nHeartland Athletics Group LLC\nSynthetic test address only, not for delivery\nManage preferences: https://heartlandathleticsgroup.com/preferences/#manage:"+"a".repeat(64)+"\nIf your management link expires, request a fresh link at https://heartlandathleticsgroup.com/preferences/.\nUnsubscribe: https://heartlandathleticsgroup.com/preferences/#unsubscribe:"+"b".repeat(64)+"\nQuestions: info@heartlandathleticsgroup.com";
const vault=createCredentialVault({key,version:"v1"}),credential=vault.seal({token:"fixture-refresh-token-123456"},"refresh");
let final=true,seen=new Set(),calls=[],finish=[],ready=true,claimTicket=ticket,queryCalls=[],proofUsed=false,completions=[];
const postgres=options=>{
 const role=options.username.split(".")[0].replace(/_login$/,"");
 assert.ok(["hag_campaign_email","hag_campaign_broker"].includes(role));assert.equal(options.ssl.rejectUnauthorized,true);
 return {begin:async fn=>fn({unsafe:async(q,args=[])=>{
  if(q.startsWith("SET LOCAL"))return [];
  if(q.startsWith("select current_user"))return [{role,login:role+"_login",narrow:true}];
  queryCalls.push([role,q]);let value;
  if(q.includes("email_campaign_native_redeem")){assert.equal(role,"hag_campaign_email");value=!proofUsed&&args[0]===id(12)&&args[1]==="a".repeat(64);if(value)proofUsed=true;}
  else if(q.includes("email_campaign_native_complete")){assert.equal(role,"hag_campaign_email");completions.push(args);value=true;}
  else if(q.includes("campaign_runtime_email_ready"))value=ready;
  else if(q.includes("campaign_runtime_email_claim")){if(seen.has(args[0]))value=null;else{seen.add(args[0]);value={ticket:claimTicket,reviewId,methodId,revision:1,channel:"email",destination,subject,body};}}
  else if(q.includes("campaign_runtime_email_generation"))value="1";
  else if(q.includes("campaign_runtime_email_prepare"))value={channel:"email",destination,subject,body:preparedBody,generation:1};
  else if(q.includes("campaign_runtime_broker_read")){assert.equal(role,"hag_campaign_broker");value={ticket:claimTicket,generation:1,scope,credential,key_version:"v1"};}
  else if(q.includes("campaign_runtime_email_authorize")){assert.equal(role,"hag_campaign_email");assert.deepEqual(args,[claimTicket,1,destination,subject,preparedBody]);value=final;}
  else if(q.includes("campaign_runtime_email_finish")){finish.push(args);value=true;}
  else throw Error("Unexpected fixture SQL");
  return [{value}];
 }}),end:async()=>{}};
};
const config={database:{email:"postgresql://hag_campaign_email_login.unrqbfngcgvqnytxbtgj:fixture@aws-0-us-east-2.pooler.supabase.com:6543/postgres",broker:"postgresql://hag_campaign_broker_login.unrqbfngcgvqnytxbtgj:fixture@aws-0-us-east-2.pooler.supabase.com:6543/postgres"},ca:"-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----",keys:{email:key},clientId:"fixture.apps.googleusercontent.com",clientSecret:"fixture-client-secret-123456"};
const fetchFixture=async(url,o)=>{calls.push(url);assert.equal(o.redirect,"error");
 if(url==="https://oauth2.googleapis.com/token"){assert.equal(new URLSearchParams(o.body).get("refresh_token"),"fixture-refresh-token-123456");return new Response(JSON.stringify({access_token:"fixture-access-token-123456",token_type:"Bearer",expires_in:300}),{status:200});}
 assert.equal(url,"https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
 const raw=Buffer.from(JSON.parse(o.body).raw,"base64url").toString();
 assert.match(raw,/multipart\/alternative/);assert.match(raw,/To: fixture@example\.com/);
 return new Response('{"id":"fixture_receipt"}',{status:200});
};
const rt=createFunctionalCampaignFixture({mode:"isolated-acceptance",config,postgres,fetchFixture,vaultFor:v=>v==="v1"?vault:null,clock:()=>epoch*1000,emailOnly:true,brandedEmail:true});
const req=n=>new Request("https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email",{method:"POST",headers:{"x-hag-timestamp":String(epoch),"x-hag-nonce":id(n),"x-hag-signature":campaignWorkerSignature({channel:"email",key,epoch,nonce:id(n)})}});
ready=false;assert.equal((await rt.email(req(7))).status,503);assert.equal(calls.length,0);
ready=true;assert.equal((await rt.email(req(7))).status,204);assert.equal(calls.length,2);assert.deepEqual(finish[0],[ticket,"accepted","fixture_receipt"]);
assert.equal((await rt.email(req(7))).status,204);assert.equal(calls.length,2);
final=false;claimTicket=id(8);assert.equal((await rt.email(req(9))).status,503);assert.equal(calls.length,3);assert.deepEqual(finish.at(-1),[claimTicket,"held",null]);
assert.equal((await rt.sms(req(10))).status,503);assert.equal(calls.length,3);
assert.equal(queryCalls.filter(([role,q])=>role==="hag_campaign_broker"&&!q.includes("broker_read")).length,0);
await rt.close();
const nr=createFunctionalCampaignFixture({mode:"isolated-acceptance",config,postgres,fetchFixture,vaultFor:v=>v==="v1"?vault:null,clock:()=>epoch*1000,emailOnly:true,brandedEmail:true,nativeOnly:true});
const wake=(headers={},body="{}")=>new Request("https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email",{method:"POST",headers:{"x-hag-campaign-native-nonce":id(12),"x-hag-campaign-native-proof":"a".repeat(64),...headers},body});
final=true;claimTicket=id(11);
assert.equal((await nr.email(req(12))).status,403);
assert.equal((await nr.email(wake({"x-hag-signature":"a".repeat(64)}))).status,403);
assert.equal((await nr.email(wake({},"{\"recipient\":\"x@example.com\"}"))).status,400);
assert.equal((await nr.email(wake({"x-hag-campaign-native-proof":"b".repeat(64)}))).status,403);
assert.equal(calls.length,3);
assert.equal((await nr.email(wake())).status,204);assert.equal(calls.length,5);assert.deepEqual(completions,[[id(12),204]]);
assert.equal((await nr.email(wake())).status,403);assert.equal(calls.length,5);
await nr.close();
// Actual gateway route represented in an isolated fixture. Signature bridge remains canonical.
let redeemed=false,bridgeCalls=0;
const hostedWake=nativeCampaignWake({hostedRoute:true,key,clock:()=>epoch*1000,execute:async(q,args)=>{
 if(q.includes("redeem")){const v=!redeemed&&args[0]===id(12)&&args[1]==="a".repeat(64);if(v)redeemed=true;return {rows:[{value:v}]};}
 assert.deepEqual(args,[id(12),204]);return {rows:[{value:true}]};
},worker:async request=>{bridgeCalls++;assert.equal(request.url,CAMPAIGN_PUBLIC_URL);assert.equal(request.headers.get("x-hag-signature"),campaignWorkerSignature({channel:"email",key,epoch,nonce:id(12)}));return new Response(null,{status:204});}});
const hostWake=(url,proof="a".repeat(64))=>new Request(url,{method:"POST",headers:{"x-hag-campaign-native-nonce":id(12),"x-hag-campaign-native-proof":proof},body:"{}"});
assert.equal((await hostedWake(hostWake(CAMPAIGN_PUBLIC_URL))).status,403);
assert.equal((await hostedWake(hostWake(CAMPAIGN_HOSTED_URL+"?x=1"))).status,403);
assert.equal((await hostedWake(hostWake(CAMPAIGN_HOSTED_URL,"b".repeat(64)))).status,403);
assert.equal(bridgeCalls,0);
assert.equal((await hostedWake(hostWake(CAMPAIGN_HOSTED_URL))).status,204);
assert.equal((await hostedWake(hostWake(CAMPAIGN_HOSTED_URL))).status,403);
assert.equal(bridgeCalls,1);

const poison=new Proxy({}, {get(){throw Error("Locked hosted runtime read config");}});
assert.equal((await createHostedCampaignRuntime(poison).email(poison)).status,503);
console.log("PASS: integrated restricted email+broker identities, exact prepared body, encrypted grant, branded MIME, final consent fence, replay, held outcome, SMS locked.");
