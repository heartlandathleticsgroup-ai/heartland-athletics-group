// Full-schema disposable acceptance; loopback TLS only, no external provider.
import assert from "node:assert/strict";
import {randomUUID} from "node:crypto";
import {Buffer} from "node:buffer";
import postgres from "npm:postgres@3.4.9";
import {createReleaseRuntime} from "../release/gmail/runtime/runtime.mjs";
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
const work=(nonce=randomUUID())=>{const timestamp=Math.floor(Date.now()/1000);return runtime.worker(new Request(WORKER_URL,{method:"POST",headers:{"content-type":"application/json","x-hag-timestamp":String(timestamp),"x-hag-nonce":nonce,"x-hag-signature":workerSignature({key:workerKey,timestamp,nonce})},body:"{}"}));};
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
 const nonce=randomUUID(),response=await work(nonce);assert.equal(response.status,200);assert.equal((await response.json()).outcome,"accepted-not-delivered");
 assert.equal((await work(nonce)).status,409);
 assert.equal((await (await work()).json()).outcome,"empty");
 assert.equal(sends,1);assert.equal(refreshes,1);
 const managed=await (await pref({action:"sport-manage",token:links.manage})).json();assert.equal(managed.ok,true);assert.ok(managed.editToken);
 assert.equal((await (await pref({action:"sport-manage",token:links.manage})).json()).ok,false);
 const edit={action:"sport-edit",token:managed.editToken,sports:[],updates:["general"],adult:false,consent:false,version:"hag-sports-v1"};
 assert.equal((await (await pref(edit)).json()).ok,true);
 assert.equal((await (await pref(edit)).json()).ok,false);
 assert.equal(await scalar("select count(*)::int as value from hag_private.sport_audience('basketball','camps-clinics','email')"),0);
 assert.equal((await (await pref({action:"unsubscribe",token:links.unsubscribe})).json()).ok,true);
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
}finally{if(runtime)await runtime.close();await owner.end({timeout:1});}
