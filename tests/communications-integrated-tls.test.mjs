// Real pinned Deno/Postgres driver; fake providers only. Test runner allows loopback TLS only.
import assert from "node:assert/strict";
import {createHmac,randomUUID} from "node:crypto";
import {Buffer} from "node:buffer";
import postgres from "npm:postgres@3.4.9";
import {createHostedCommunicationsRuntime,HOSTED_COMMUNICATIONS_ENTRY_UNLOCKED} from "../release/gmail/communications-entry.mjs";
import {canonicalWorker,createIntegratedCommunications,createEmailOnlyCommunications,COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED} from "../release/gmail/runtime/integrated-communications.mjs";
import {createCredentialVault} from "../release/gmail/runtime/backend.mjs";
import {campaignWorkerSignature} from "../release/gmail/runtime/campaign-signed-workers-fixture.mjs";
import {smsWorkerSignature,SMS_WORKER_URL} from "../release/gmail/runtime/twilio-worker-candidate.mjs";
import {TWILIO_INBOUND} from "../release/gmail/runtime/twilio-webhook.mjs";
import {STATUS_URL} from "../release/gmail/runtime/twilio-status-candidate.mjs";
import {createRestrictedCampaignExecutor} from "../release/gmail/runtime/campaign-restricted-driver-candidate.mjs";
const port=Number(Deno.env.get("HAG_TEST_PORT")),ca=await Deno.readTextFile(Deno.env.get("HAG_TEST_CA")),wrongCa=await Deno.readTextFile(Deno.env.get("HAG_TEST_WRONG_CA"));
const host="aws-1-us-east-2.pooler.supabase.com",base="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/";
const kinds=["sms_intake","sms_inbound","sms_dispatch","sms_receipts","campaign_email","campaign_sms","campaign_broker","campaign_receipts"];
const urls=Object.fromEntries(kinds.map((k,i)=>[k,"postgresql://hag_"+k+"_login.unrqbfngcgvqnytxbtgj:fixture-runtime-password-"+(i+1)+"@"+host+":6543/postgres"]));
const owner=postgres({host:"127.0.0.1",port,database:"hag_integrated_qa",username:"hag_test_owner",password:"fixture-owner-not-for-production",ssl:{ca,servername:host,rejectUnauthorized:true},prepare:false,max:1,connect_timeout:5});
let opened=[],queries=[];
const local=(override={})=>options=>{
 assert.equal(options.host,host);assert.equal(options.port,6543);assert.equal(options.ssl.rejectUnauthorized,true);assert.equal(options.prepare,false);assert.equal(options.max,1);
 const username=options.username.split(".")[0];assert.ok(kinds.includes(username.slice(4,-6)));
 opened.push(username);
 const db=postgres({...options,host:"127.0.0.1",port,database:"hag_integrated_qa",username,ssl:{...options.ssl,...override}});
 return {begin:fn=>db.begin(tx=>fn({array:(...a)=>tx.array(...a),unsafe:(q,args)=>{queries.push([username,q]);return tx.unsafe(q,args);}})),end:o=>db.end(o)};
};
const key=x=>x.repeat(4);
const vault={key:key("0123456789abcdef"),version:"fixture"};
const config={runtime:"isolated-acceptance",ca,vault,clientId:"fixture.apps.googleusercontent.com",clientSecret:"fixture-client-secret-123456",sms:{database:Object.fromEntries(["intake","inbound","dispatch","receipts"].map(k=>[k,urls["sms_"+k]])),accountSid:"AC"+"a".repeat(32),serviceSid:"MG"+"b".repeat(32),number:"+18005550123",authToken:"c".repeat(32),apiKeySid:"SK"+"d".repeat(32),apiSecret:"e".repeat(32),joinKey:key("123456789abcdef0"),workerKey:key("23456789abcdef01"),enrollment:true,dispatch:true},campaign:{database:Object.fromEntries(["email","sms","broker","receipts"].map(k=>[k,urls["campaign_"+k]])),keys:{email:key("3456789abcdef012"),sms:key("456789abcdef0123")}},flags:{inbound:true,receipts:true,campaignEmail:true,campaignSms:true}};
const sms=config.sms,phone="+12025550123",email="integrated-fixture@example.com";
const ackSid="SM"+"1".repeat(32),campaignSid="SM"+"2".repeat(32);
let calls=[],behavior="normal",runtime,emailRuntime;
const loadReceipts=new Map();let originalUnsubscribe;
const scalar=async(q,args=[])=>{const rows=await owner.unsafe(q,args);assert.equal(rows.length,1);return rows[0].value;};
const callback=(url,fields,{bad=false,internal=false}={})=>{
 const p=new URLSearchParams(fields),signature=createHmac("sha1",sms.authToken).update(url+[...p.keys()].sort().map(k=>k+p.get(k)).join("")).digest("base64");
 return new Request(internal?"http://edge-internal/"+url.split("/").at(-1):url,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded","x-twilio-signature":bad?"A".repeat(27)+"=":signature},body:p});
};
const inbound=(body,sid="SM"+"3".repeat(32),options={})=>callback(TWILIO_INBOUND,{AccountSid:sms.accountSid,MessagingServiceSid:sms.serviceSid,MessageSid:sid,From:phone,To:sms.number,Body:body},options);
const receipt=(sid,opts={})=>callback(STATUS_URL,{AccountSid:sms.accountSid,MessagingServiceSid:sms.serviceSid,MessageSid:sid,From:sms.number,To:phone,MessageStatus:"delivered"},opts);
// Scheduler wire contract: accept only pg_net's exact empty JSON object, and
// preserve the previously signed bodyless request. No DB/provider calls here.
for(const [kind,name] of [["email","hag-campaign-email"],["sms","hag-campaign-sms"],["ack","hag-sms-worker"]]){
 const target=base+name;
 const headers={"content-type":"application/json","x-hag-timestamp":"1795839000","x-hag-nonce":"00000000-0000-4000-8000-000000000001","x-hag-signature":"a".repeat(64)};
 const request=(body,extra={})=>new Request(target,{method:"POST",headers:{...headers,...extra},body});
 const normalized=await canonicalWorker(request("{}"),kind);
 assert.equal(normalized.url,target);assert.equal(normalized.body,null);
 assert.equal(normalized.headers.get("x-hag-signature"),headers["x-hag-signature"]);
 assert.equal(normalized.headers.has("content-type"),false);
 assert.equal((await canonicalWorker(new Request(target,{method:"POST",headers}),kind)).body,null);
 for(const body of ["","null","[]","{ }",'{"x":1}',"{}\n","{}"+"x".repeat(10000)])await assert.rejects(()=>canonicalWorker(request(body),kind));
 for(const extra of [{"content-type":"text/plain"},{"content-length":"3"},{"content-encoding":"gzip"},{origin:"https://evil.invalid"}])await assert.rejects(()=>canonicalWorker(request("{}",extra),kind));
}
const worker=(channel,nonce=randomUUID(),offset=0,internal=false,json=false)=>{
 const epoch=Math.floor(Date.now()/1000)+offset;
 const signature=channel==="ack"?smsWorkerSignature({key:sms.workerKey,epoch,nonce}):campaignWorkerSignature({channel,key:config.campaign.keys[channel],epoch,nonce});
 const name=channel==="ack"?"hag-sms-worker":"hag-campaign-"+channel;
 return new Request(internal?"http://edge-internal/"+name:base+name,{method:"POST",headers:{"x-hag-timestamp":String(epoch),"x-hag-nonce":nonce,"x-hag-signature":signature,...(json?{"content-type":"application/json"}:{})},...(json?{body:"{}"}:{})});
};
const fakeFetch=async(url,o)=>{
 assert.equal(o.method,"POST");assert.equal(o.redirect,"error");assert.ok(o.signal);
 if(url==="https://oauth2.googleapis.com/token"){
  calls.push("refresh");assert.equal(new URLSearchParams(o.body).get("refresh_token"),"fixture-refresh-token-123456");
  if(behavior==="revoke")await owner.unsafe("update hag_private.campaign_channel_gate set enabled=false where channel='email'");
  return new Response(JSON.stringify({access_token:"fixture-access-token-123456",token_type:"Bearer",expires_in:300}),{status:200});
 }
 if(url==="https://gmail.googleapis.com/gmail/v1/users/me/messages/send"){
  calls.push("email");assert.equal(o.headers.Authorization,"Bearer fixture-access-token-123456");
  const mime=Buffer.from(JSON.parse(o.body).raw,"base64url").toString("utf8");
  if(behavior==="load"||behavior==="load-failure"){
   const to=mime.match(/^To: (load-\d+@example\.com)\r?$/m)?.[1];assert.ok(to);
   assert.ok(!loadReceipts.has(to),"Repeated provider submission");
   const body=Buffer.from(mime.split("\r\n\r\n")[1],"base64").toString("utf8");
   const token=body.match(/#unsubscribe:([a-f0-9]{64})/)?.[1];assert.ok(token);
   loadReceipts.set(to,token);
   if(behavior==="load-failure")return new Response("synthetic invalid provider response",{status:502});
   return new Response(JSON.stringify({id:"fixture_load_"+loadReceipts.size}),{status:200});
  }
  assert.match(mime,/To: integrated-fixture@example\.com/);
  const body=Buffer.from(mime.split("\r\n\r\n")[1],"base64").toString("utf8");
  assert.match(body,/Unsubscribe: https:\/\/heartlandathleticsgroup\.com\/preferences\/#unsubscribe:[a-f0-9]{64}/);
  originalUnsubscribe=body.match(/#unsubscribe:([a-f0-9]{64})/)[1];
  assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_final_send_fence where authorized_at is not null"),1);
  return new Response(JSON.stringify({id:"fixture_gmail_accepted"}),{status:200});
 }
 assert.equal(url,"https://api.twilio.com/2010-04-01/Accounts/"+sms.accountSid+"/Messages.json");
 const p=new URLSearchParams(o.body);assert.equal(p.get("To"),phone);assert.equal(p.get("StatusCallback"),STATUS_URL);assert.equal(p.get("MessagingServiceSid"),sms.serviceSid);
 const ack=p.get("Body").includes("subscription is confirmed");calls.push(ack?"ack":"sms");
 const sid=ack?ackSid:campaignSid;
 if(!ack){assert.match(p.get("Body"),/Reply STOP to opt out/);assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_final_send_fence f join hag_private.campaign_delivery_queue q on q.ticket=f.ticket where q.channel='sms' and f.authorized_at is not null"),1);}
 // Simulate an early, valid receipt before the provider acceptance is recorded.
 assert.equal((await runtime.status(receipt(sid,{internal:true}))).status,204);
 return new Response(JSON.stringify({sid,account_sid:sms.accountSid,messaging_service_sid:sms.serviceSid,to:phone}),{status:201});
};
const stage=async(channel,expected=1,limit=10)=>{
 const draft=randomUUID(),rules=[{sport:"basketball",update:"camps-clinics"}];
 const review=await owner.begin(async tx=>{
  await tx.unsafe("select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true),set_config('request.jwt.claims','{\"session_id\":\"00000000-0000-4000-8000-000000000002\",\"aal\":\"aal2\"}',true),set_config('hag.fixture.gate','authorized',true)");
  await tx.unsafe("insert into auth.mfa_amr_claims(session_id,created_at,updated_at,authentication_method) values('00000000-0000-4000-8000-000000000002',now(),now(),'totp')");
  await tx.unsafe("set local role authenticated");
  const rows=await tx.unsafe("select public.hag_sport_admin_drafts('save',$1::uuid,0,'Fixture','Body',$2::jsonb,$3) as value",[draft,tx.json(rules),channel]);assert.equal(rows[0].value.ok,true);
  const r=(await tx.unsafe("select public.hag_sport_admin_campaign_review('review',$1::uuid,1) as value",[draft]))[0].value.reviewId;
  const approval=(await tx.unsafe("select public.hag_sport_admin_campaign_review('approve',$1::uuid,1,$2::uuid) as value",[draft,r]))[0].value;assert.equal(approval.state,"approved");return r;
 });
 assert.equal(await scalar("select hag_private.campaign_stage($1::uuid,clock_timestamp()+interval '1 hour')::int as value",[review]),expected);
 await owner.unsafe("update hag_private.campaign_send_authorization set authorized=true,max_units=$2 where review_id=$1::uuid",[review,limit]);
 return review;
};
try{
 assert.equal(HOSTED_COMMUNICATIONS_ENTRY_UNLOCKED,false);assert.equal(COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED,false);
 const poison=new Proxy({}, {get(){throw Error("Disabled runtime touched request");}});
 for(const k of ["email","sms","ack","inbound","status"])assert.equal((await createHostedCommunicationsRuntime()[k](poison)).status,503);
 assert.throws(()=>createIntegratedCommunications({mode:"release-candidate",config,postgres:local(),fetcher:fakeFetch}));
 runtime=createIntegratedCommunications({mode:"isolated-acceptance",config,postgres:local(),fetcher:fakeFetch});
 assert.equal(opened.length,8);assert.equal(new Set(opened).size,8);
 // Worker-only gateway stress acceptance: a bounded concurrent batch of
 // invalid proofs and cross-channel signatures must never reach a DB query.
 // Synthetic requests execute in-process, not against the hosted gateway.
 const queryBaseline=queries.length;
 const rejected=[];
 for(const kind of ["email","sms","ack"]){
  for(let i=0;i<40;i++){
   const valid=worker(kind,randomUUID(),0,false,true);
   const headers=new Headers(valid.headers);
   headers.set("x-hag-signature","0".repeat(64));
   rejected.push(runtime[kind](new Request(valid.url,{method:"POST",headers,body:"{}"})));
  }
  for(const offset of [-120,120])rejected.push(runtime[kind](worker(kind,randomUUID(),offset,false,true)));
 }
 for(const [from,to] of [["email","sms"],["sms","ack"],["ack","email"]]){
  const source=worker(from,randomUUID(),0,false,true),destination=worker(to);
  rejected.push(runtime[to](new Request(destination.url,{method:"POST",headers:source.headers,body:"{}"})));
 }
 for(const result of await Promise.all(rejected))assert.equal(result.status,403);
 assert.equal(queries.length,queryBaseline);assert.deepEqual(calls,[]);
 console.log("PASS: 129 concurrent synthetic bad, stale, future and cross-lane proofs denied before DB or provider calls");
 assert.equal((await runtime.email(worker("email"))).status,503);
 assert.equal((await runtime.sms(worker("sms"))).status,503);
 assert.equal((await runtime.ack(worker("ack",randomUUID(),-120))).status,403);
 assert.equal((await runtime.inbound(inbound("STOP",undefined,{bad:true}))).status,403);
 assert.deepEqual(calls,[]);
 // Authenticate and prove each narrow role over real TLS, including failure modes.
 for(const override of [{ca:wrongCa},{servername:"wrong.invalid"}]){
  const ex=createRestrictedCampaignExecutor({mode:"isolated-acceptance",postgres:local(override),url:urls.campaign_email,ca,kind:"email"});
  try{await assert.rejects(ex.execute("select hag_private.campaign_channel_ready($1) as value",["email"]));}finally{await ex.close();}
 }
 await owner.unsafe("update hag_private.sms_enrollment_gate set enabled=true");
 const join=await runtime.join({requestId:randomUUID(),version:"hag-sports-v1",form:{name:"Fixture",adult:true,email:{enabled:false},sms:{enabled:true,destination:phone,sports:["basketball"],updates:["camps-clinics"],consent:true}},catalog:["basketball"]});
 assert.match(join.command,/^JOIN [a-f0-9]{24}$/);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sms_join_pending"),1);
 assert.equal((await runtime.inbound(inbound(join.command,"SM"+"4".repeat(32),{internal:true}))).status,200);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sms_confirmation_outbox where state='queued'"),1);
 await owner.unsafe("update hag_private.sms_release_gate set enabled=true");
 await owner.unsafe("update hag_private.sms_budget_limits set daily_segments=30,monthly_segments=30");
 // Unknown timezone must prevent sending even after local test approval.
 assert.equal((await runtime.ack(worker("ack"))).status,204);assert.deepEqual(calls,[]);
 // The denied claim also consumes the production one-per-minute rate bucket.
 // Reset only the disposable fixture bucket instead of sleeping or weakening production SQL.
 await owner.unsafe("delete from hag_private.subscription_abuse where scope='sms-ack-minute' and bucket='all'");
 // Disposable fixture only: extra synthetic zone covers US quiet-hours gap.
 await owner.unsafe("alter table hag_private.sms_recipient_timezone drop constraint sms_recipient_timezone_zone_check");
 await owner.unsafe("insert into hag_private.sms_jurisdiction_policy values('IL','08:00','19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day')");
 await owner.unsafe("insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by) select m.id,v,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000001' from hag_private.hag_contact_methods m cross join lateral (select z as v from unnest(array['America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago','Asia/Kolkata']) z where (clock_timestamp() at time zone z)::time between time '08:05' and time '18:55' limit 1) tz where m.destination=$1",[phone]);
 assert.equal(await scalar("select hag_private.sms_quiet_allowed(id,clock_timestamp()) as value from hag_private.hag_contact_methods where destination=$1",[phone]),true);
 const ackNonce=randomUUID();assert.equal((await runtime.ack(worker("ack",ackNonce,0,false,true))).status,204);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sms_confirmation_outbox where state='accepted'"),1);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sms_delivery_state where status='delivered'"),1);
 assert.equal((await runtime.ack(worker("ack",ackNonce))).status,204);assert.deepEqual(calls,["ack"]);
 // Configure only disposable test Gmail generation and test sender attestation.
 const encrypted=createCredentialVault(vault).seal({token:"fixture-refresh-token-123456"},"refresh");
 assert.equal(await scalar("select hag_private.gmail_store(0,$1,$2) as value",[encrypted,vault.version]),true);
 await owner.unsafe("update hag_private.gmail_connection set enabled=true where singleton");
 assert.equal(await scalar("select hag_private.sport_email_signup(gen_random_uuid(),'Fixture',true,$1,array['basketball'],array['camps-clinics'],true,'hag-sports-v1',$2,'fixture') as value",[email,"a".repeat(64)]),true);
 await owner.unsafe("insert into hag_private.campaign_email_sender_review(singleton,generation,postal_footer,approved,expires_at,reviewed_scope) values(true,1,'Synthetic test address only, not for delivery',true,clock_timestamp()+interval '1 hour','https://www.googleapis.com/auth/gmail.send')");
 await owner.unsafe("update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10 where channel='email'");
 await owner.unsafe("update hag_private.sms_release_gate set enabled=false");
 assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_channel_gate where channel='sms' and enabled"),0);
 // Email-only candidate must work with no Twilio credentials or SMS identities.
 const emailConfig={runtime:config.runtime,ca,vault,clientId:config.clientId,clientSecret:config.clientSecret,campaign:{database:{email:urls.campaign_email,broker:urls.campaign_broker},keys:{email:config.campaign.keys.email}},flags:{campaignEmail:true}};
 Object.defineProperty(emailConfig,"sms",{get(){throw Error("Email touched SMS config");}});
 const count=opened.length;
 const emailFetch=async(url,options)=>{assert.ok(url==="https://oauth2.googleapis.com/token"||url==="https://gmail.googleapis.com/gmail/v1/users/me/messages/send");return fakeFetch(url,options);};
 assert.equal((await createEmailOnlyCommunications({mode:config.runtime,config:{runtime:config.runtime,flags:{campaignEmail:false}},postgres:()=>{throw Error("Disabled email opened driver");},fetcher:emailFetch}).email(poison)).status,503);
 assert.throws(()=>createEmailOnlyCommunications({mode:"release-candidate",config:emailConfig,postgres:local(),fetcher:emailFetch}));
 assert.throws(()=>createEmailOnlyCommunications({mode:config.runtime,config:{...emailConfig,campaign:{...emailConfig.campaign,keys:{email:vault.key}}},postgres:local(),fetcher:emailFetch}),/Independent private keys/);
 emailRuntime=createEmailOnlyCommunications({mode:config.runtime,config:emailConfig,postgres:local(),fetcher:emailFetch});
 assert.deepEqual(opened.slice(count).sort(),["hag_campaign_broker_login","hag_campaign_email_login"]);
 for(const k of ["sms","ack","inbound","status"])assert.equal((await emailRuntime[k](poison)).status,503);
 await assert.rejects(()=>emailRuntime.join(poison),/disabled/);
 const er=await stage("email");
 const en=randomUUID(),sn=randomUUID();
 assert.equal((await emailRuntime.email(worker("email",en,0,true,true))).status,204);
 assert.deepEqual(calls,["ack","refresh","email"]);
 assert.equal((await runtime.email(worker("email",en))).status,204);
 await owner.unsafe("update hag_private.sms_release_gate set enabled=true");
 await owner.unsafe("update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10 where channel='sms'");
 const sr=await stage("sms");
 assert.equal((await runtime.sms(worker("sms",sn,0,false,true))).status,204);
 assert.equal((await runtime.sms(worker("sms",sn))).status,204);
 assert.deepEqual(calls,["ack","refresh","email","sms"]);
 assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_delivery_queue where state='accepted'"),2);
 assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_delivery_queue where channel='sms' and delivery_status='delivered'"),1);
 assert.equal((await runtime.status(receipt(campaignSid))).status,204);
 assert.equal((await runtime.status(receipt(campaignSid,{bad:true}))).status,403);
 // STOP persists suppression, START never reenrolls.
 assert.equal((await runtime.inbound(inbound("STOP","SM"+"5".repeat(32)))).status,200);
 assert.equal((await runtime.inbound(inbound("START","SM"+"6".repeat(32)))).status,200);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id where m.destination=$1 and p.status='active'",[phone]),0);
 // Consent/gate changes between OAuth refresh and final authorization must not send.
 await stage("email");behavior="revoke";
 assert.equal((await emailRuntime.email(worker("email"))).status,503);
 assert.deepEqual(calls,["ack","refresh","email","sms","refresh"]);
 assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_delivery_queue where channel='email' and state='held'"),1);
 assert.equal(queries.some(([u,q])=>u==="hag_sms_receipts_login"&&q.includes("sms_receive_receipt")),false);
 assert.ok(queries.some(([u,q])=>u==="hag_campaign_receipts_login"&&q.includes("campaign_runtime_receipts_record")));
 // Real disposable database + fake provider: unsubscribe using the link
 // actually rendered into the previous message, then stage a fresh cohort.
 assert.ok(originalUnsubscribe);
 const removed=await scalar("select hag_private.subscription_redeem($1,'unsubscribe') as value",[originalUnsubscribe]);assert.equal(removed.ok,true);
 assert.equal(await scalar("select count(*)::int as value from hag_private.hag_suppressions s join hag_private.hag_contact_methods m on m.id=s.contact_method_id where m.destination=$1 and s.active",[email]),1);
 await owner.unsafe("update hag_private.campaign_channel_gate set enabled=true,daily_units=60,monthly_units=60 where channel='email'");
 for(let i=0;i<24;i++)assert.equal(await scalar("select hag_private.sport_email_signup(gen_random_uuid(),'Load fixture',true,$1,array['basketball'],array['camps-clinics'],true,'hag-sports-v1',$2,'fixture') as value",["load-"+i+"@example.com","a".repeat(64)]),true);
 const loadReview=await stage("email",24,24);
 behavior="load";
 // Deliver 20 distinct synthetic recipients, followed by one ambiguous
 // provider failure. The held ticket must never be retried.
 for(let i=0;i<20;i++)assert.equal((await emailRuntime.email(worker("email",randomUUID(),0,false,true))).status,204);
 assert.equal(loadReceipts.size,20);
 behavior="load-failure";
 assert.equal((await emailRuntime.email(worker("email"))).status,503);
 assert.equal(loadReceipts.size,21);
 behavior="load";
 for(let i=0;i<3;i++)assert.equal((await emailRuntime.email(worker("email"))).status,204);
 assert.equal(loadReceipts.size,24);
 assert.equal((await emailRuntime.email(worker("email"))).status,204);
 assert.equal(loadReceipts.size,24);
 assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_delivery_queue where review_id=$1::uuid and state='accepted' and delivery_status='accepted-not-delivered'",[loadReview]),23);
 assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_delivery_queue where review_id=$1::uuid and state='held'",[loadReview]),1);
 assert.equal(await scalar("select sum(units)::int as value from hag_private.campaign_unit_reservations where review_id=$1::uuid",[loadReview]),24);
 assert.equal(await scalar("select count(*)::int as value from hag_private.campaign_delivery_queue q join hag_private.hag_contact_methods m on m.id=q.method_id where q.review_id=$1::uuid and m.destination=$2",[loadReview,email]),0);
 console.log("PASS: actual isolated TLS 24-recipient cohort, 23 accepted not delivered, one ambiguous hold, exact shared reservation, no duplicate provider submission, rendered unsubscribe excluded from next campaign");

 console.log("PASS: independent email lane opens only email/broker roles, no SMS config or transport; actual Deno/Postgres TLS, eight scoped identities, signed JOIN/STOP/START, quiet-hours denial, Gmail grant and fence, Twilio acknowledgment/campaign, unified early receipts, replay, revocation and no live transport");
}finally{if(emailRuntime)await emailRuntime.close();if(runtime)await runtime.close();await owner.end({timeout:1});}
