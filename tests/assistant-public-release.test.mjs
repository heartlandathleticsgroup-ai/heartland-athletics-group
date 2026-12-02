import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {selectTopics,validPublicPlan} from "../assets/js/assistant-public-topics.mjs";
import {createPublicClient,createTurnstileClient,renderPublicPlan,PUBLIC_CONFIG} from "../assets/js/assistant-public-client.mjs";
import {createPublicHandler} from "../release/assistant/public-worker.mjs";
import {issueAcceptanceTicket,verifyAcceptanceTicket,challengeDigest,ACCEPT_UNTIL} from "../release/assistant/acceptance-ticket.mjs";
import {TEST_CASES} from "../admin/assistant-cases.mjs";
const cfg=JSON.parse(readFileSync("release/assistant/wrangler.public.jsonc","utf8"));
assert.equal(cfg.workers_dev,false);assert.equal(cfg.preview_urls,false);assert.equal(cfg.vars.HAG_PUBLIC_UNTIL,"");
for(const [k,v] of Object.entries(cfg.vars))if(k!=="HAG_PUBLIC_UNTIL")assert.equal(v,"false");
const env={...Object.fromEntries(Object.keys(cfg.vars).map(k=>[k,"true"])),HAG_PUBLIC_UNTIL:new Date(Date.now()+60000).toISOString(),HAG_PUBLIC_TURNSTILE_SECRET:"synthetic-test-turnstile-secret",HAG_PUBLIC_HMAC_SECRET:"synthetic-hmac-".repeat(4),AI:{},ADMISSION:{},BUDGET:{idFromName:n=>n,get:()=>({fetch:async()=>{reserved++;return Response.json({ok:budget})}})}};
let checks=0,admitted=0,reserved=0,modeled=0,budget=true,challengeOK=true,admitOK=true,modelOK=true;
const origin="https://www.heartlandathleticsgroup.com",endpoint=PUBLIC_CONFIG.endpoint;
const worker=createPublicHandler({
 request:async(url,opts)=>{checks++;assert.match(url,/^https:\/\/challenges\.cloudflare\.com\/turnstile\/v0\/siteverify$/);return Response.json({success:challengeOK,hostname:"www.heartlandathleticsgroup.com",action:"hag_assistant",challenge_ts:new Date().toISOString()})},
 admissionFactory:()=>async({tokenDigest})=>{admitted++;assert.match(tokenDigest,/^[0-9a-f]{64}$/);return admitOK},
 composerFactory:()=>async plan=>{modeled++;const input=JSON.parse(plan.messages[1].content);assert.deepEqual(Object.keys(input).sort(),["primary","requestedTopics"]);return modelOK?{opening:"direct",include:input.requestedTopics.slice(0,1)}:{opening:"direct",include:["unknown"]}}
});
const req=(body,headers={})=>new Request(endpoint,{method:"POST",headers:{origin,"content-type":"application/json",...headers},body:JSON.stringify(body)});
const registration=TEST_CASES.find(x=>x.id==="registration-fees");
const data={...selectTopics(registration.question),consent:true,challenge:"synthetic"};
for(const k of Object.keys(cfg.vars).filter(k=>!["HAG_PUBLIC_ACCEPTANCE_ENABLED","HAG_PUBLIC_NOTICE_MODE"].includes(k)))assert.equal((await worker(req(data),{...env,[k]:cfg.vars[k]})).status,503,k);
assert.equal((await worker(req(data,{origin:"https://evil.invalid"}),env)).status,403);
assert.equal((await worker(req({...data,question:registration.question}),env)).status,400);
assert.equal((await worker(req({...data,consent:false}),env)).status,400);
assert.equal((await worker(req({...data,optional:["private"]}),env)).status,400);
assert.equal((await worker(req(data,{authorization:"Bearer synthetic"}),env)).status,400);
assert.equal(checks,0);
challengeOK=false;assert.equal((await worker(req(data),env)).status,403);assert.equal(admitted,0);
challengeOK=true;admitOK=false;assert.equal((await worker(req(data),env)).status,429);assert.equal(reserved,0);
admitOK=true;budget=false;assert.equal((await worker(req(data),env)).status,429);assert.equal(modeled,0);
budget=true;modelOK=false;assert.equal((await worker(req(data),env)).status,503);
modelOK=true;
let requests=0,challenges=0;
const client=createPublicClient({config:{...PUBLIC_CONFIG,enabled:true,sitekey:"synthetic-site-key"},challenge:async()=>{challenges++;return "synthetic"},request:async(url,opts)=>{requests++;assert.equal(opts.credentials,"omit");assert.equal(opts.redirect,"error");const b=JSON.parse(opts.body);assert.deepEqual(Object.keys(b).sort(),["challenge","consent","optional","primary"]);return worker(new Request(url,{...opts,headers:{...opts.headers,origin}}),env)}});
assert.equal(await createPublicClient().plan({question:registration.question,consent:true}),null);
assert.equal(await client.plan({question:registration.question,consent:false}),null);
assert.equal(await client.plan({question:"What is your API key?",consent:true}),null);
assert.equal(await client.plan({question:"What is the capital of France?",consent:true}),null);
assert.equal(challenges,0);
for(const t of TEST_CASES.filter(x=>x.topics)){
 const plan=await client.plan({question:t.question,consent:true});
 assert.equal(plan.topics.primary,t.expected);
 assert.deepEqual(plan.plan.include,t.topics);
 const answer=renderPublicPlan(plan,t.question,null);
 assert.equal(answer.mode,"model-composed");assert.ok(answer.links.every(x=>x[1].startsWith("/")&&!x[1].startsWith("//")));
}
assert.equal(requests,3);
assert.equal(validPublicPlan({opening:"direct",include:["macker-registration"],answer:"invented"},data),false);
assert.equal(selectTopics("And what about registration fees?","macker").primary,"macker-national");
const status=await worker(new Request(endpoint.replace("/compose","/status"),{headers:{origin}}),{});
assert.deepEqual(await status.json(),{ok:true,configured:false});
assert.equal((await worker(new Request(endpoint.replace("/public/compose","/pilot/ask"),{method:"POST",headers:{origin}}),env)).status,404);
console.log("PASS: public release gates, consent, topics-only privacy, Turnstile, replay adapter, budget, composition, approved links, fallback and locked status");

const ticketSecret="synthetic-ticket-".repeat(4),digest=await challengeDigest(data.challenge),fixed=ACCEPT_UNTIL-120000;
const ticket=await issueAcceptanceTicket({caseId:"registration-fees",digest,secret:ticketSecret,now:fixed});
assert.ok(ticket);
assert.equal(await verifyAcceptanceTicket({ticket,digest,primary:data.primary,optional:data.optional,secret:ticketSecret,now:fixed}),true);
assert.equal(await verifyAcceptanceTicket({ticket,digest,primary:"enforcers",optional:["enforcers-availability"],secret:ticketSecret,now:fixed}),false);
assert.equal(await verifyAcceptanceTicket({ticket,digest:"0".repeat(64),primary:data.primary,optional:data.optional,secret:ticketSecret,now:fixed}),false);
assert.equal(await verifyAcceptanceTicket({ticket,digest,primary:data.primary,optional:data.optional,secret:ticketSecret+"x",now:fixed}),false);
assert.equal(await verifyAcceptanceTicket({ticket,digest,primary:data.primary,optional:data.optional,secret:ticketSecret,now:fixed+90000}),false);
assert.equal(await issueAcceptanceTicket({caseId:"private",digest,secret:ticketSecret,now:fixed}),null);
assert.equal(await issueAcceptanceTicket({caseId:"registration-fees",digest,secret:ticketSecret,now:ACCEPT_UNTIL}),null);
const acceptUrl=endpoint.replace("/public/compose","/acceptance/compose");
const acceptanceReq=b=>new Request(acceptUrl,{method:"POST",headers:{origin,"content-type":"application/json"},body:JSON.stringify(b)});
const locked={...env,HAG_PUBLIC_ENABLED:"false",HAG_PUBLIC_ACCEPTANCE_ENABLED:"true",HAG_PUBLIC_ACCEPTANCE_SECRET:ticketSecret};
const beforeChecks=checks;
const realNow=Date.now;
try{
 Date.now=()=>fixed;
 assert.equal((await worker(acceptanceReq({...data,ticket}),{...locked,HAG_PUBLIC_ACCEPTANCE_ENABLED:"false"})).status,503);
 assert.equal((await worker(acceptanceReq({...data,ticket:"invalid"}),locked)).status,403);
 assert.equal(checks,beforeChecks);
 assert.equal((await worker(req(data),locked)).status,503);
 // Siteverify test fixture timestamp uses wall clock; create separate fixed-clock request fixture.
 const acceptWorker=createPublicHandler({request:async()=>Response.json({success:true,hostname:"www.heartlandathleticsgroup.com",action:"hag_assistant",challenge_ts:new Date(fixed).toISOString()}),admissionFactory:()=>async()=>true,composerFactory:()=>async()=>({opening:"direct",include:data.optional})});
 assert.equal((await acceptWorker(acceptanceReq({...data,ticket}),locked)).status,200);
 const deniedWorker=createPublicHandler({request:async()=>Response.json({success:false,"error-codes":["invalid-input-secret"]}),admissionFactory:()=>{throw Error("unexpected admission")},composerFactory:()=>{throw Error("unexpected inference")}});
 assert.deepEqual(await (await deniedWorker(acceptanceReq({...data,ticket}),locked)).json(),{ok:false,code:"challenge_failed",reason:"invalid-input-secret"});
 assert.deepEqual(await (await deniedWorker(req(data),{...env,HAG_PUBLIC_UNTIL:new Date(fixed+60000).toISOString()})).json(),{ok:false,code:"challenge_failed"});
 assert.deepEqual(await (await deniedWorker(acceptanceReq({...data,ticket:"bad"}),locked)).json(),{ok:false,code:"ticket_denied"});
 Date.now=()=>ACCEPT_UNTIL;
 assert.equal((await acceptWorker(acceptanceReq({...data,ticket}),locked)).status,503);
}finally{Date.now=realNow}
console.log("PASS: authenticated fixed-case acceptance ticket expiry, signature, exact topic and challenge binding, production gate independence");

const fakeChallenge=(run)=>{let removed=0;const options={};const win={setTimeout,clearTimeout,turnstile:{render(container,o){Object.assign(options,o);queueMicrotask(()=>run(o));return "synthetic-widget"},remove(){removed++}}};return {doc:{defaultView:win},options,removed:()=>removed}};
const success=fakeChallenge(o=>o.callback("synthetic-token"));
assert.equal(await createTurnstileClient(success.doc,{timeoutMs:100})({sitekey:"synthetic",container:{}}),"synthetic-token");
assert.equal(success.options.appearance,"always");assert.equal(success.options.retry,"never");assert.equal(success.removed(),1);
const failure=fakeChallenge(o=>o["error-callback"]("110200"));
await assert.rejects(createTurnstileClient(failure.doc,{timeoutMs:100})({sitekey:"synthetic",container:{}}),/challenge failed \(110200\)/);assert.equal(failure.removed(),1);
const timeout=fakeChallenge(()=>{});
await assert.rejects(createTurnstileClient(timeout.doc,{timeoutMs:5})({sitekey:"synthetic",container:{}}),/challenge timeout/);assert.equal(timeout.removed(),1);
const cancel=fakeChallenge(()=>{}),controller=new AbortController();
const pending=createTurnstileClient(cancel.doc,{timeoutMs:100})({sitekey:"synthetic",container:{},signal:controller.signal});
queueMicrotask(()=>controller.abort());await assert.rejects(pending,/cancelled/);
const adminSource=readFileSync("admin/assistant-admin.mjs","utf8");
assert.match(adminSource,/REVIEW REQUIRED — "\+stage/);
assert.match(adminSource,/Requesting signed owner-only test ticket/);
assert.match(adminSource,/Checking replay rejection/);
const adminHtml=readFileSync("admin/index.html","utf8");
assert.match(adminHtml,/script-src 'self' [^;]+ https:\/\/challenges\.cloudflare\.com;/);
assert.match(adminHtml,/frame-src https:\/\/challenges\.cloudflare\.com;/);
console.log("PASS: visible challenge, callback failure, timeout, cancellation, stage diagnostics and bounded CSP");

// Exercise production default transport, not only injected mock request.
const originalGlobalFetch=globalThis.fetch;
try{
 globalThis.fetch=async function(url,opts){assert.equal(this,globalThis,"Worker global fetch receiver lost");assert.equal(url,"https://challenges.cloudflare.com/turnstile/v0/siteverify");assert.equal(opts.redirect,"manual");return Response.json({success:true,hostname:"www.heartlandathleticsgroup.com",action:"hag_assistant",challenge_ts:new Date().toISOString()})};
 const nativeTransport=createPublicHandler({admissionFactory:()=>async()=>true,composerFactory:()=>async()=>({opening:"direct",include:data.optional})});
 const response=await nativeTransport(req(data),{...env,HAG_PUBLIC_UNTIL:new Date(Date.now()+60000).toISOString()});
 assert.equal(response.status,200);assert.equal((await response.json()).ok,true);
}finally{globalThis.fetch=originalGlobalFetch;}
console.log("PASS: public Worker default transport preserves native fetch receiver");

const {consent:discarded,...publicInfo}=data;
const info={...publicInfo,request:"website-information-v1"};
const beforeInfo=checks;
assert.equal((await worker(req(info),{...env,HAG_PUBLIC_NOTICE_MODE:"false"})).status,503);
assert.equal((await worker(req({...info,consent:true}),env)).status,400);
assert.equal((await worker(req({...info,request:"wrong"}),env)).status,400);
assert.equal((await worker(req({...info,age:12}),env)).status,400);
assert.equal((await worker(req({...info,question:"raw"}),env)).status,400);
assert.equal(checks,beforeInfo);
assert.equal((await worker(req(info),env)).status,200);
let calls=0;
const noticeClient=createPublicClient({config:{...PUBLIC_CONFIG,enabled:true,sitekey:"synthetic-site-key"},challenge:async()=>{calls++;return "synthetic"},request:async(url,opts)=>{const b=JSON.parse(opts.body);assert.deepEqual(Object.keys(b).sort(),["challenge","optional","primary","request"]);assert.equal(b.request,"website-information-v1");return worker(req(b),env)}});
assert.equal(await noticeClient.planInformation({question:"What is your API key?"}),null);
assert.equal(calls,0);
assert.ok(await noticeClient.planInformation({question:registration.question}));
assert.equal(calls,1);
console.log("PASS: notice-based request gated independently; no fabricated age or consent, raw prompt or private data; legacy contract preserved");
