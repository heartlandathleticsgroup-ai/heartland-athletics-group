import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {createRelay} from "../release/assistant-admin/relay-core.mjs";
import {createAssistantAdminApi,ASSISTANT_RELAY_RELEASED} from "../admin/assistant-admin.mjs";
const origin="https://heartlandathleticsgroup.com",bearer="test.test.test",secret="synthetic-test-only-".repeat(3),key="publishable-test";
const req=(body,headers={},url="https://example.invalid/functions/v1/hag-assistant-admin")=>new Request(url,{method:"POST",headers:{origin,authorization:"Bearer "+bearer,"content-type":"application/json",...headers},body:JSON.stringify(body)});
let calls=[],state="authorized",providerStatus=200;
const workerStatus={ok:true,enabled:false,freePlanVerified:false,stopped:false,dayUsed:0,minuteUsed:0,dayCap:100,minuteCap:5,model:"test",publicLaunch:false,unexpectedSecret:"must not leak"};
const request=async(url,options)=>{
 calls.push({url,options});
 if(url.includes("/rest/v1/rpc/")){assert.equal(options.headers.authorization,"Bearer "+bearer);return Response.json(state);}
 assert.match(url,/^https:\/\/hag-assistant-pilot\.heartlandathleticsgroup\.workers\.dev\/pilot\//);
 assert.equal(options.headers.authorization,"Bearer "+secret);assert.notEqual(options.headers.authorization,"Bearer "+bearer);
 if(url.endsWith("/ask")){assert.equal(JSON.parse(options.body).question,"When is Gus Macker?");return Response.json({ok:true,result:{id:"macker",answer:"Synthetic test",mode:"guide",unexpectedSecret:"discard"}},{status:providerStatus});}
 return Response.json({...workerStatus,stopped:url.endsWith("/stop")},{status:providerStatus});
};
const relay=createRelay({enabled:true,freePlanVerified:true,publishableKey:key,pilotSecret:secret,request});
assert.equal((await createRelay({request})(req({action:"status"}))).status,503);assert.equal(calls.length,0);
assert.equal((await relay(req({action:"status"},{origin:"https://evil.invalid"}))).status,403);
assert.equal((await relay(req({action:"status"},{authorization:"bad"}))).status,403);
assert.equal((await relay(req({action:"test",caseId:"event",question:"real visitor data"}))).status,400);
assert.equal((await relay(req({action:"test",caseId:"unknown"}))).status,400);
assert.equal((await relay(req({action:"stop",confirm:false}))).status,400);assert.equal(calls.length,0);
state="challenge";assert.equal((await relay(req({action:"status"}))).status,403);assert.equal(calls.length,1);
state="authorized";const status=await (await relay(req({action:"status"}))).json();assert.equal(status.dayCap,100);assert.equal(status.publicLaunch,false);assert.equal(status.compositionAvailable,false);assert.equal(status.syntheticCaseCount,7);assert.equal(status.pilotExpiresAt,null);assert.equal(status.unexpectedSecret,undefined);
const test=await (await relay(req({action:"test",caseId:"event"}))).json();assert.equal(test.passed,true);assert.equal(test.modelEvidence,false);assert.equal(test.compositionRequired,false);assert.equal(test.expected,"macker");assert.equal(test.unexpectedSecret,undefined);
const stop=await (await relay(req({action:"stop",confirm:true}))).json();assert.equal(stop.stopped,true);
providerStatus=503;assert.equal((await relay(req({action:"status"}))).status,503);
assert.equal(ASSISTANT_RELAY_RELEASED,true);
let browserCalls=0,allowed=true;
const browserApi=createAssistantAdminApi({enabled:false,allowed:()=>allowed,getBearer:async()=>bearer,publishableKey:key,request:async()=>{browserCalls++;return Response.json({ok:true});}});
await assert.rejects(browserApi.status());assert.equal(browserCalls,0);
const liveApi=createAssistantAdminApi({enabled:true,allowed:()=>allowed,getBearer:async()=>bearer,publishableKey:key,request:async(url,opts)=>{browserCalls++;assert.match(url,/supabase\.co\/functions\/v1\/hag-assistant-admin$/);assert.equal(opts.headers.authorization,"Bearer "+bearer);return Response.json({ok:true});}});
await liveApi.status();assert.equal(browserCalls,1);assert.throws(()=>liveApi.stop(false));assert.throws(()=>liveApi.test("bad"));
allowed=false;await assert.rejects(liveApi.status());assert.equal(browserCalls,1);
const html=readFileSync("admin/index.html","utf8"),auth=readFileSync("admin/auth.js","utf8"),entry=readFileSync("release/assistant-admin/index.ts","utf8");
assert.match(html,/data-module="assistant"/);assert.match(html,/data-assistant-stop disabled/);assert.match(auth,/assistantAdmin\?\.clear\(\)/);assert.match(entry,/RELEASE_ENABLED=true/);assert.match(entry,/Deno\.env\.get\("HAG_AI_PILOT_SECRET"\)/);assert.match(entry,/Deno\.env\.get\("SUPABASE_ANON_KEY"\)/);
console.log("PASS: locked relay, existing authorized session, fixed synthetic cases, separate server credential, no raw provider leakage, explicit stop and browser guard");

const assistantSource=readFileSync("admin/assistant-admin.mjs","utf8");assert.match(assistantSource,/b\.dataset\.module==="assistant"&&selectAssistantModule\(root,allowed\)/);assert.match(auth,/assistant-admin\.mjs\?v=4/);


const compositionQuestion="Can I register for Gus Macker and what are the entry fees?";
let compositionResult={id:"macker-national",answer:"Synthetic composed response",mode:"guide",topics:["macker-national"]};
const compositionRelay=createRelay({enabled:true,freePlanVerified:true,publishableKey:key,pilotSecret:secret,request:async(url,opts)=>{
 if(url.includes("/rest/v1/rpc/"))return Response.json("authorized");
 assert.equal(JSON.parse(opts.body).question,compositionQuestion);return Response.json({ok:true,result:compositionResult});
}});
const compositionTest=async()=> (await (await compositionRelay(req({action:"test",caseId:"registration-fees"}))).json());
let evidence=await compositionTest();assert.equal(evidence.passed,false);assert.equal(evidence.modelEvidence,false);
compositionResult={...compositionResult,mode:"model-composed",topics:["macker-national","macker-registration"]};
evidence=await compositionTest();assert.equal(evidence.passed,true);assert.equal(evidence.modelEvidence,true);
compositionResult={...compositionResult,topics:["macker-national","private"]};
evidence=await compositionTest();assert.equal(evidence.passed,false);assert.equal(evidence.modelEvidence,false);
console.log("PASS: local fallback cannot pass multi-topic model acceptance, required topics validated");

const {safeAcceptanceDenial}=await import("../admin/assistant-admin.mjs");
for(const code of ["ticket_denied","challenge_failed"])assert.equal(await safeAcceptanceDenial(Response.json({ok:false,code},{status:403})),"HTTP 403 — "+code);
assert.equal(await safeAcceptanceDenial(Response.json({ok:false,code:"secret-data"},{status:403})),"HTTP 403 — unclassified rejection");
assert.equal(await safeAcceptanceDenial(new Response("unexpected HTML",{status:403})),"HTTP 403 — unclassified rejection");
assert.equal(await safeAcceptanceDenial(Response.json({ok:false,code:"ticket_denied"},{status:503})),"HTTP 503 — unclassified rejection");
console.log("PASS: safe hosted rejection classification");

assert.equal(await safeAcceptanceDenial(Response.json({ok:false,code:"challenge_failed",reason:"hostname-mismatch"},{status:403})),"HTTP 403 — challenge_failed — hostname-mismatch");
assert.equal(await safeAcceptanceDenial(Response.json({ok:false,code:"challenge_failed",reason:"arbitrary secret payload"},{status:403})),"HTTP 403 — challenge_failed");
