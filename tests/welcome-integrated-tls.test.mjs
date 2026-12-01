// Full-schema disposable acceptance; loopback TLS only, no external provider.
import assert from "node:assert/strict";
import {randomUUID,createHmac} from "node:crypto";
import {Buffer} from "node:buffer";
import postgres from "npm:postgres@3.4.9";
import {createReleaseRuntime} from "../release/gmail/runtime/runtime.mjs";
import {createIntegratedCommunications} from "../release/gmail/runtime/integrated-communications.mjs";
import {smsWorkerSignature,SMS_WORKER_URL} from "../release/gmail/runtime/twilio-worker-candidate.mjs";
import {TWILIO_INBOUND} from "../release/gmail/runtime/twilio-webhook.mjs";
import {STATUS_URL} from "../release/gmail/runtime/twilio-status-candidate.mjs";
import {createCredentialVault} from "../release/gmail/runtime/backend.mjs";
import {workerSignature,WORKER_URL} from "../release/gmail/runtime/signed-worker-candidate.mjs";
const port=Number(Deno.env.get("HAG_TEST_PORT")),ca=await Deno.readTextFile(Deno.env.get("HAG_TEST_CA"));
const host="aws-1-us-east-2.pooler.supabase.com",db="hag_welcome_qa",base="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-subscriptions",origin="https://heartlandathleticsgroup.com";
const owner=postgres({host:"127.0.0.1",port,database:db,username:"hag_test_owner",password:"fixture-owner-not-for-production",ssl:{ca,servername:host,rejectUnauthorized:true},prepare:false,max:1});
const roles=["hag_gmail_control_login","hag_gmail_dispatch_login","hag_subscription_gateway_login"];
const url=(i)=>"postgresql://"+roles[i]+".unrqbfngcgvqnytxbtgj:fixture-welcome-password-"+i+"@"+host+":6543/postgres";
const vault={key:"0123456789abcdef".repeat(4),version:"fixture"},outbox={key:"123456789abcdef0".repeat(4),version:"fixture"},workerKey="23456789abcdef01".repeat(4);
const config={runtime:"approved-runtime",oauth:true,send:true,preferences:true,sportPreferences:true,ca,vault,outbox,workerKey,controlDb:url(0),dispatchDb:url(1),gatewayDb:url(2),clientId:"fixture.apps.googleusercontent.com",clientSecret:"fixture-client-secret",postalFooter:"Fictional address for isolated acceptance only",publishableKey:"sb_publishable_fixture"};
const scalar=async(q,a=[])=>{const r=await owner.unsafe(q,a);assert.equal(r.length,1);return r[0].value;};
const local=options=>{const username=options.username.split(".")[0];assert.ok([...roles,"hag_sms_intake_login"].includes(username));assert.equal(options.ssl.rejectUnauthorized,true);return postgres({...options,host:"127.0.0.1",port,database:db,username});};
let runtime,refreshes=0,sends=0,links;
const fakeFetch=async(url,o)=>{
 assert.equal(o.redirect,"error");assert.equal(o.method,"POST");assert.ok(o.signal);
 if(url==="https://oauth2.googleapis.com/token"){refreshes++;assert.equal(new URLSearchParams(o.body).get("refresh_token"),"fixture-refresh-token");return Response.json({access_token:"fixture-access-token",token_type:"Bearer",expires_in:300});}
 assert.equal(url,"https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
 sends++;const raw=Buffer.from(JSON.parse(o.body).raw,"base64url").toString("utf8");
 assert.match(raw,/Subject: Welcome to Heartland Athletics Group/);
 assert.match(raw,/To: welcome-fixture@example\.com/);
 assert.match(raw,/No additional confirmation is required/);
 assert.match(raw,/add no-reply@heartlandathleticsgroup\.com to your contacts/);
 links={manage:raw.match(/#manage:([a-f0-9]{64})/)?.[1],unsubscribe:raw.match(/#unsubscribe:([a-f0-9]{64})/)?.[1]};
 assert.ok(links.manage&&links.unsubscribe&&links.manage!==links.unsubscribe);
 return Response.json({id:"fixture_welcome_accepted"});
};
const pref=(payload)=>runtime.preferences(new Request(base+(payload.action==="unsubscribe"?"/unsubscribe":""),{method:"POST",headers:{origin,"content-type":"application/json"},body:JSON.stringify(payload)}));
const work=(nonce=randomUUID(),target=runtime)=>{const timestamp=Math.floor(Date.now()/1000);return target.worker(new Request(WORKER_URL,{method:"POST",headers:{"content-type":"application/json","x-hag-timestamp":String(timestamp),"x-hag-nonce":nonce,"x-hag-signature":workerSignature({key:workerKey,timestamp,nonce})},body:"{}"}));};
try{
 const credential=createCredentialVault(vault).seal({token:"fixture-refresh-token"},"refresh");
 assert.equal(await scalar("select hag_private.gmail_store(0,$1,$2) as value",[credential,vault.version]),true);
 runtime=createReleaseRuntime({config:{...config,smsIntake:{enabled:true,mode:"isolated-acceptance",databaseUrl:"postgresql://hag_sms_intake_login.unrqbfngcgvqnytxbtgj:fixture-runtime-password-1@"+host+":6543/postgres",number:"+18005550123",joinKey:"3456789abcdef012".repeat(4)}},postgres:local,fetcher:fakeFetch});
 const payload={action:"sport-subscribe",requestId:randomUUID(),version:"hag-sports-v1",form:{name:"Welcome Fixture",adult:true,email:{enabled:true,destination:"welcome-fixture@example.com",sports:["basketball"],updates:["camps-clinics","general"],consent:true},sms:{enabled:false,destination:"",sports:[],updates:[],consent:false}}};
 assert.equal((await pref(payload)).status,503);
 assert.equal(sends,0);
 // The existing public sport form now reaches only the restricted SMS
 // intake capability, independent of Gmail send authorization.
 const smsPayload={...payload,requestId:randomUUID(),form:{...payload.form,email:{enabled:false,destination:"",sports:[],updates:[],consent:false},sms:{enabled:true,destination:"+12025550123",sports:["basketball"],updates:["general"],consent:true}}};
 assert.equal((await pref(smsPayload)).status,202);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sms_join_pending"),0);
 await owner.unsafe("update hag_private.sms_enrollment_gate set enabled=true");
 const joinResponse=await pref({...smsPayload,requestId:randomUUID()});
 assert.equal(joinResponse.status,202);
 const joinBody=await joinResponse.json();assert.match(joinBody.smsConfirmation.command,/^JOIN [a-f0-9]{24}$/);
 assert.equal(joinBody.smsConfirmation.number,"+18005550123");
 assert.equal(await scalar("select count(*)::int as value from hag_private.sms_join_pending"),1);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sport_preferences where status='active'"),0);
 const mixed={...payload,requestId:randomUUID(),form:{...payload.form,sms:smsPayload.form.sms}};
 assert.equal((await pref(mixed)).status,503);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sms_join_pending"),1);
 assert.equal(sends,0);assert.equal(refreshes,0);

 await owner.begin(async tx=>{await tx.unsafe("set local role hag_gmail_release_operator");assert.equal((await tx.unsafe("select hag_private.gmail_record_sender_review(1,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true) as value"))[0].value,true);assert.equal((await tx.unsafe("select hag_private.gmail_enable_reviewed(1) as value"))[0].value,true);});
 assert.equal((await pref(payload)).status,202);
 assert.equal((await pref(payload)).status,202);
 assert.equal(await scalar("select count(*)::int as value from hag_private.subscription_email_outbox"),1);
 assert.equal(await scalar("select count(*)::int as value from hag_private.hag_contact_methods where channel='email' and verified_at is null"),1);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sport_preferences where status='active'"),1);
 assert.equal((await work()).status,409);assert.equal(sends,0);assert.equal(refreshes,0);
 await owner.unsafe("update hag_private.gmail_scheduler_state set enabled=true");
 const nonce=randomUUID(),other=createReleaseRuntime({config,postgres:local,fetcher:fakeFetch});
 try{
  const results=await Promise.all([work(nonce),work(randomUUID(),other)]);
  assert.deepEqual(results.map(r=>r.status).sort(),[200,409]);
  const response=results.find(r=>r.status===200);
  assert.equal((await response.json()).outcome,"accepted-not-delivered");
 }finally{await other.close();}
 assert.equal(await scalar("select count(*)::int as value from hag_private.gmail_worker_nonces"),1);
 console.log("PASS: independent signed worker instances admit one request and one durable ticket");
 assert.equal((await work(nonce)).status,409);
 assert.equal((await work()).status,409);
 assert.equal(sends,1);assert.equal(refreshes,1);
 const managed=await (await pref({action:"sport-manage",token:links.manage})).json();assert.equal(managed.ok,true);assert.ok(managed.editToken);
 assert.equal((await (await pref({action:"sport-manage",token:links.manage})).json()).ok,false);
 const edit={action:"sport-edit",token:managed.editToken,sports:[],updates:["general"],adult:false,consent:false,version:"hag-sports-v1"};
 assert.equal((await (await pref(edit)).json()).ok,true);
 assert.equal((await (await pref(edit)).json()).ok,false);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sport_audience('basketball','camps-clinics','email')"),0);
 // Email delivery can be paused independently of existing standard opt-out links.
 // This instance has no SMS configuration and must never contact Google.
 const paused=createReleaseRuntime({config:{...config,send:false},postgres:options=>{
  assert.ok(roles.includes(options.username.split(".")[0]));return local(options);
 },fetcher:async()=>{throw Error("Paused email must not contact provider");}});
 try{
  const pausedPref=p=>paused.preferences(new Request(base+(p.action==="unsubscribe"?"/unsubscribe":""),{method:"POST",headers:{origin,"content-type":"application/json"},body:JSON.stringify(p)}));
  assert.equal((await pausedPref({...payload,requestId:randomUUID()})).status,503);
  assert.equal((await work(randomUUID(),paused)).status,503);
  assert.equal((await (await pausedPref({action:"unsubscribe",token:links.unsubscribe})).json()).ok,true);
  assert.equal(sends,1);assert.equal(refreshes,1);
 }finally{await paused.close();}
 console.log("PASS: standard unsubscribe works during independent email delivery pause without SMS or provider traffic");
 assert.equal(await scalar("select count(*)::int as value from hag_private.hag_suppressions where active"),1);
 assert.equal((await pref({...payload,requestId:randomUUID()})).status,202);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sport_preferences where status='active'"),0);
 assert.equal(sends,1);
 // Broken optional SMS configuration is isolated from the email gateway.
 const emailOnly=createReleaseRuntime({config:{...config,smsIntake:{enabled:true,mode:"isolated-acceptance",databaseUrl:"invalid",number:"+18005550123",joinKey:"invalid"}},postgres:local,fetcher:fakeFetch});
 try{
  const catalog=await emailOnly.preferences(new Request(base,{method:"POST",headers:{origin,"content-type":"application/json"},body:JSON.stringify({action:"sport-catalog"})}));
  assert.equal(catalog.status,200);
  assert.equal((await emailOnly.preferences(new Request(base,{method:"POST",headers:{origin,"content-type":"application/json"},body:JSON.stringify(smsPayload)}))).status,400);
  assert.equal(sends,1);
 }finally{await emailOnly.close();}
 console.log("PASS: full-schema welcome single opt-in, one acknowledgment over real TLS, rendered preference edit and unsubscribe, replay and suppression, no external provider");
 // Exercise the actual installed non-destructive owner pause in disposable DB.
 const beforePause=await scalar("select generation as value from hag_private.gmail_connection");
 assert.equal(await scalar("select hag_private.gmail_scheduler_pause() as value"),true);
 assert.equal(await scalar("select not enabled and credential is not null and generation>$1 as value from hag_private.gmail_connection",[beforePause]),true);
 assert.equal(await scalar("select not enabled as value from hag_private.gmail_scheduler_state"),true);
 assert.equal((await pref({...payload,requestId:randomUUID()})).status,503);
 assert.equal((await work()).status,409);
 assert.equal(await scalar("select count(*)::int as value from hag_private.hag_suppressions where active"),1);
 assert.equal(sends,1);assert.equal(refreshes,1);
 console.log("PASS: durable owner pause retains Gmail credential and suppression; new enrollment and welcome dispatch blocked");
 // Continue the SAME pending public-form record through the actual signed
 // inbound/dispatch/unified-receipt adapters on independent restricted TLS logins.
 // No direct SQL consent activation, real carrier request or real phone number.
 const kinds=["sms_intake","sms_inbound","sms_dispatch","sms_receipts","campaign_email","campaign_sms","campaign_broker","campaign_receipts"];
 const urls=Object.fromEntries(kinds.map((k,i)=>[k,"postgresql://hag_"+k+"_login.unrqbfngcgvqnytxbtgj:fixture-runtime-password-"+(i+1)+"@"+host+":6543/postgres"]));
 const sms={database:Object.fromEntries(["intake","inbound","dispatch","receipts"].map(k=>[k,urls["sms_"+k]])),accountSid:"AC"+"a".repeat(32),serviceSid:"MG"+"b".repeat(32),number:"+18005550123",authToken:"c".repeat(32),apiKeySid:"SK"+"d".repeat(32),apiSecret:"e".repeat(32),joinKey:"3456789abcdef012".repeat(4),workerKey:"456789abcdef0123".repeat(4),enrollment:true,dispatch:true};
 const smsPhone=smsPayload.form.sms.destination,ackSid="SM"+"1".repeat(32);
 let smsSends=0,combined;
 const signed=(target,fields,bad=false)=>{
  const form=new URLSearchParams(fields);
  const sig=createHmac("sha1",sms.authToken).update(target+[...form.keys()].sort().map(k=>k+form.get(k)).join("")).digest("base64");
  return new Request(target,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded","x-twilio-signature":bad?"A".repeat(27)+"=":sig},body:form});
 };
 const inbound=(body,n,bad=false,from=smsPhone)=>signed(TWILIO_INBOUND,{AccountSid:sms.accountSid,MessagingServiceSid:sms.serviceSid,MessageSid:"SM"+n.repeat(32),From:from,To:sms.number,Body:body},bad);
 const receipt=()=>signed(STATUS_URL,{AccountSid:sms.accountSid,MessagingServiceSid:sms.serviceSid,MessageSid:ackSid,From:sms.number,To:smsPhone,MessageStatus:"delivered"});
 const ack=(nonce=randomUUID())=>{const epoch=Math.floor(Date.now()/1000);return combined.ack(new Request(SMS_WORKER_URL,{method:"POST",headers:{"content-type":"application/json","x-hag-timestamp":String(epoch),"x-hag-nonce":nonce,"x-hag-signature":smsWorkerSignature({key:sms.workerKey,epoch,nonce})},body:"{}"}));};
 try{
  combined=createIntegratedCommunications({mode:"isolated-acceptance",config:{runtime:"isolated-acceptance",ca,vault,clientId:config.clientId,clientSecret:config.clientSecret,sms,campaign:{database:Object.fromEntries(["email","sms","broker","receipts"].map(k=>[k,urls["campaign_"+k]])),keys:{email:"56789abcdef01234".repeat(4),sms:"6789abcdef012345".repeat(4)}},flags:{inbound:true,receipts:true,campaignEmail:false,campaignSms:false}},postgres:options=>{const username=options.username.split(".")[0];assert.ok(kinds.includes(username.slice(4,-6)));return postgres({...options,host:"127.0.0.1",port,database:db,username});},fetcher:async(target,o)=>{
   assert.equal(target,"https://api.twilio.com/2010-04-01/Accounts/"+sms.accountSid+"/Messages.json");
   const form=new URLSearchParams(o.body);assert.equal(form.get("To"),smsPhone);assert.equal(form.get("StatusCallback"),STATUS_URL);assert.match(form.get("Body"),/Reply STOP to opt out or HELP for help/);
   smsSends++;assert.equal(smsSends,1);
   assert.equal((await combined.status(receipt())).status,204);
   return Response.json({sid:ackSid,account_sid:sms.accountSid,messaging_service_sid:sms.serviceSid,to:smsPhone},{status:201});
  }});
  const cmd=joinBody.smsConfirmation.command;
  assert.equal((await combined.inbound(inbound(cmd,"2",true))).status,403);
  assert.equal(await scalar("select count(*)::int as value from hag_private.sport_preferences where status='active'"),0);
  assert.equal((await combined.inbound(inbound(cmd,"3",false,"+12025550124"))).status,200);
  assert.equal(await scalar("select count(*)::int as value from hag_private.sport_preferences where status='active'"),0);
  assert.equal((await combined.inbound(inbound(cmd,"4"))).status,200);
  assert.equal(await scalar("select count(*)::int as value from hag_private.sport_audience(null,'general','sms')"),1);
  assert.equal((await combined.inbound(inbound(cmd,"4"))).status,200);
  assert.equal(await scalar("select count(*)::int as value from hag_private.sms_confirmation_outbox where state='queued'"),1);
  await owner.unsafe("update hag_private.sms_release_gate set enabled=true");
  await owner.unsafe("update hag_private.sms_budget_limits set daily_segments=10,monthly_segments=10");
  assert.equal((await ack()).status,204);assert.equal(smsSends,0);
  await owner.unsafe("delete from hag_private.subscription_abuse where scope='sms-ack-minute' and bucket='all'");
  await owner.unsafe("insert into hag_private.sms_jurisdiction_policy values('IL','08:00','19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day')");
  await owner.unsafe("insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by) select m.id,v,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000001' from hag_private.hag_contact_methods m cross join lateral (select z as v from unnest(array['America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','Pacific/Guam','Pacific/Pago_Pago']) z where (clock_timestamp() at time zone z)::time between time '08:05' and time '18:55' limit 1) tz where m.destination=$1",[smsPhone]);
  const inWindow=await scalar("select exists(select 1 from hag_private.sms_recipient_timezone z join hag_private.hag_contact_methods m on m.id=z.method_id where m.destination=$1 and hag_private.sms_quiet_allowed(m.id,clock_timestamp())) as value",[smsPhone]);
  if(inWindow){
  const n=randomUUID();assert.equal((await ack(n)).status,204);
  assert.equal(smsSends,1);assert.equal((await ack(n)).status,204);assert.equal(smsSends,1);
  assert.equal(await scalar("select count(*)::int as value from hag_private.sms_confirmation_outbox where state='accepted'"),1);
  assert.equal(await scalar("select count(*)::int as value from hag_private.sms_delivery_state where status='delivered'"),1);
  assert.equal((await combined.status(receipt())).status,204);
  }else{
   // Outside every allowed zone's window, assert denial rather than
   // weakening the recipient timezone constraint. Full accepted/receipt
   // evidence is exercised by the separate integrated TLS test.
   assert.equal((await ack()).status,204);assert.equal(smsSends,0);
   console.log("SKIP: public JOIN acknowledgment acceptance outside all approved US windows; quiet-hours denial verified");
  }

  await owner.unsafe("update hag_private.sms_enrollment_gate set enabled=false");
  await owner.unsafe("update hag_private.sms_release_gate set enabled=false");
  for(const [word,digit] of [["HELP","5"],["STOP","6"],["START","7"]]){
   const r=await combined.inbound(inbound(word,digit));assert.equal(r.status,200);assert.equal(await r.text(),"<Response/>");
  }
  assert.equal(await scalar("select count(*)::int as value from hag_private.sport_audience(null,'general','sms')"),0);
  assert.equal(await scalar("select count(*)::int as value from hag_private.hag_suppressions s join hag_private.hag_contact_methods m on m.id=s.contact_method_id where s.active and m.channel='sms'"),1);
  assert.equal(await scalar("select count(*)::int as value from hag_private.hag_suppressions s join hag_private.hag_contact_methods m on m.id=s.contact_method_id where s.active and m.channel='email'"),1);
  assert.equal(smsSends,inWindow?1:0);assert.equal(sends,1);
  console.log("PASS: public-form JOIN to signed carrier callback, pending consent, wrong sender and tamper denial, replay, quiet-hours gate, conditional ack/early receipt or quiet-hours denial, STOP/HELP/START while paused, separate suppression");
 }finally{if(combined)await combined.close();}

}finally{if(runtime)await runtime.close();await owner.end({timeout:1});}
