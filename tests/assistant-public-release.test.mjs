import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {selectTopics,validPublicPlan} from "../assets/js/assistant-public-topics.mjs";
import {createPublicClient,renderPublicPlan,PUBLIC_CONFIG} from "../assets/js/assistant-public-client.mjs";
import {createPublicHandler} from "../release/assistant/public-worker.mjs";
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
for(const k of Object.keys(cfg.vars).filter(k=>k!=="HAG_PUBLIC_ACCEPTANCE_ENABLED"))assert.equal((await worker(req(data),{...env,[k]:cfg.vars[k]})).status,503,k);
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
