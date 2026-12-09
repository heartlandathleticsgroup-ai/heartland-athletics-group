import assert from "node:assert/strict";
import {createInquiryTransport} from "../release/inquiries/transport-candidate.mjs";
import {createRestrictedInquiryExecutor,restrictedStatement} from "../release/inquiries/restricted-executor-candidate.mjs";
import {createInquiryNotificationWorker,notificationMime} from "../release/inquiries/notification-worker-candidate.mjs";
import {parseInquiryDetail,attachNativeInquiryLookup} from "../admin/native-inquiry-lookup.mjs";
const id="22222222-2222-4222-8222-222222222222",ticket="33333333-3333-4333-8333-333333333333",origin="https://heartlandathleticsgroup.com",now=Date.now();
const request=()=>new Request(origin+"/api/inquiries",{method:"POST",headers:{origin,"content-type":"application/json"},body:JSON.stringify({challenge:"fixture-challenge",inquiry:{requestId:id,name:"Test",email:"test@example.invalid",phone:"",interest:"General question",message:"Private inquiry"}})});
let admitted=0,action="hag_inquiry";const h=createInquiryTransport({mode:"isolated",secret:"fixture",now:()=>now,request:async()=>Response.json({success:true,hostname:new URL(origin).hostname,action,challenge_ts:new Date(now).toISOString()}),execute:async(op,args)=>{assert.equal(op,"admit");assert.match(args[6],/^[a-f0-9]{64}$/);assert.notEqual(args[6],"fixture-challenge");return ++admitted===1}});
action="hag_assistant";assert.equal((await h(request())).status,403);assert.equal(admitted,0);action="hag_inquiry";assert.equal((await h(request())).status,202);assert.equal((await h(request())).status,409);
assert.throws(()=>restrictedStatement("ingress","broker",[ticket,1]));assert.throws(()=>restrictedStatement("worker","admit",[]));assert.throws(()=>restrictedStatement("broker","claim",[]));
const ex=createRestrictedInquiryExecutor({mode:"isolated",kind:"worker",query:async(sql,args)=>{assert.match(sql,/inquiry_runtime_claim/);assert.deepEqual(args,[]);return {rows:[{value:null}]}}});assert.equal(await ex("claim",[]),null);
let send=0,auth=true,finished=0;
const mock=async(url,init)=>{
 if(url.includes("oauth2.googleapis.com"))return Response.json({access_token:"fixture_access_token_1234",token_type:"Bearer",expires_in:3600,scope:"https://www.googleapis.com/auth/gmail.send"});
 send++;assert.equal(url,"https://gmail.googleapis.com/gmail/v1/users/me/messages/send");assert.equal(JSON.parse(init.body).raw,notificationMime(id));return Response.json({id:"fixture_provider"});
};
const worker=createInquiryNotificationWorker({mode:"isolated",execute:async(op,args)=>{if(op==="claim")return {ticket,generation:1,inquiryId:id};if(op==="authorize")return auth;if(op==="finish"){finished++;return true;}throw Error("unexpected");},brokerExecute:async(op,args)=>({ticket,generation:1,scope:"https://www.googleapis.com/auth/gmail.send",credential:"fixture",key_version:"fixture"}),vaultFor:()=>({version:"fixture",open:()=>({token:"fixture_refresh_token_1234"})}),request:mock,clientId:"fixture.apps.googleusercontent.com",clientSecret:"fixture_secret_token_1234"});
auth=false;assert.deepEqual(await worker(),{state:"held"});assert.equal(send,0);auth=true;assert.deepEqual(await worker(),{state:"accepted"});assert.equal(send,1);assert.equal(finished,1);
assert.deepEqual(await createInquiryNotificationWorker()(),{state:"locked"});
const mime=Buffer.from(notificationMime(id),"base64url").toString();assert.match(mime,/To: jhawkins@heartlandathleticsgroup.com/);assert.ok(!mime.includes("test@example.invalid"));assert.ok(!mime.includes("Private inquiry"));
assert.throws(()=>parseInquiryDetail({id,notification:"sent"},id));assert.equal(parseInquiryDetail(null,id),null);assert.ok(attachNativeInquiryLookup(null).clear);
console.log("Native inquiry transport, capability isolation, Gmail broker, fixed recipient and admin projection fixtures passed");

const direct=createInquiryTransport({mode:"isolated",endpoint:"edge",secret:"fixture",now:()=>now,request:async()=>Response.json({success:true,hostname:"www.heartlandathleticsgroup.com",action:"hag_inquiry",challenge_ts:new Date(now).toISOString()}),execute:async()=>true});
const edge="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiries",www="https://www.heartlandathleticsgroup.com";
const pre=await direct(new Request(edge,{method:"OPTIONS",headers:{origin:www,"access-control-request-method":"POST","access-control-request-headers":"content-type"}}));assert.equal(pre.status,204);assert.equal(pre.headers.get("access-control-allow-origin"),www);
const body=await request().json();
const posted=await direct(new Request(edge,{method:"POST",headers:{origin:www,"content-type":"application/json"},body:JSON.stringify(body)}));assert.equal(posted.status,202);assert.equal(posted.headers.get("access-control-allow-origin"),www);
assert.equal((await direct(new Request(edge,{method:"POST",headers:{origin:"https://evil.invalid","content-type":"application/json"},body:JSON.stringify(body)}))).status,403);
const {createHostedInquiryRuntime,isInquiryWorkerRequest}=await import("../release/inquiries/hosted-runtime-candidate.mjs");
const locked=createHostedInquiryRuntime({kind:"ingress",read:()=>{throw Error("read must remain locked")}});assert.equal((await locked()).status,503);

// Supabase may deliver either canonical or gateway-stripped routes. Reject other paths and query strings.
const stripped=new URL(edge);stripped.pathname='/hag-inquiries';
assert.equal((await direct(new Request(stripped,{method:'OPTIONS',headers:{origin:www,'access-control-request-method':'POST','access-control-request-headers':'content-type'}}))).status,204);
assert.equal((await direct(new Request(stripped,{method:'POST',headers:{origin:www,'content-type':'application/json'},body:JSON.stringify(body)}))).status,202);
for(const suffix of ['/hag-inquiries/','/wrong','/hag-inquiries?x=1'])assert.equal((await direct(new Request(stripped.origin+suffix,{method:'POST',headers:{origin:www,'content-type':'application/json'},body:JSON.stringify(body)}))).status,403);
const workerURL='https://unrqbfngcgvqnytxbtgj.supabase.co';
for(const path of ['/functions/v1/hag-inquiry-worker','/hag-inquiry-worker'])assert.equal(isInquiryWorkerRequest(new Request(workerURL+path,{method:'POST',headers:{'content-type':'application/json'},body:'{}'})),true);
for(const path of ['/hag-inquiry-worker/','/wrong','/hag-inquiry-worker?x=1'])assert.equal(isInquiryWorkerRequest(new Request(workerURL+path,{method:'POST',headers:{'content-type':'application/json'},body:'{}'})),false);
assert.equal(isInquiryWorkerRequest(new Request(workerURL+'/hag-inquiry-worker',{method:'POST',headers:{origin:www,'content-type':'application/json'},body:'{}'})),false);
