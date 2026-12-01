import assert from "node:assert/strict";
import {createEmailAcceptance} from "../release/gmail/email-only-acceptance.mjs";
import {checkSignedAcceptance} from "../release/gmail/signed-hosted-acceptance.mjs";
const now=1796148000000,key="0123456789abcdef".repeat(4),ref="unrqbfngcgvqnytxbtgj",host="aws-1-us-east-2.pooler.supabase.com",ca="-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----";
const login={dispatch:"hag_gmail_dispatch_login",gateway:"hag_subscription_gateway_login"},roles={dispatch:"hag_gmail_dispatch",gateway:"hag_subscription_runtime"};
const url=k=>"postgresql://"+login[k]+"."+ref+":fixture@"+host+":6543/postgres";
const values={HAG_GMAIL_DISPATCH_DATABASE_URL:url("dispatch"),HAG_SUBSCRIPTION_DATABASE_URL:url("gateway"),HAG_DATABASE_CA_PEM:ca,HAG_GMAIL_WORKER_KEY:key};
let queries=[],closes=0,admission=false;
const pg=o=>{const k=o.username.startsWith(login.dispatch)?"dispatch":"gateway";return {async begin(fn){return fn({array:v=>v,async unsafe(q,args){if(q.startsWith("SET "))return [];if(q.includes("current_user"))return [{role:roles[k],login:login[k],narrow:true}];queries.push(q);if(k==="dispatch"){assert.equal(q,"select hag_private.gmail_external_admit($1::uuid,$2::bigint) as value");return [{value:admission}];}assert.equal(q,"select hag_private.sport_public_catalog() as value");return [{value:[{code:"basketball",label:"Basketball"}]}];}})},async end(){closes++}}};
const config={postgres:pg,read:n=>values[n],clock:()=>now};
const worker=createEmailAcceptance({...config,kind:"worker"});
const transport=(url,opts)=>worker(new Request(url,opts));
assert.equal(await checkSignedAcceptance({key,transport,clock:()=>now}),"pass");
assert.equal(queries.length,1);assert.equal(closes,1);
admission=true;assert.equal(await checkSignedAcceptance({key,transport,clock:()=>now}),"admission-review");assert.equal(queries.length,2);
const prefs=createEmailAcceptance({...config,kind:"preferences"});
const call=(body,origin="https://heartlandathleticsgroup.com",path="")=>prefs(new Request("https://"+ref+".supabase.co/functions/v1/hag-subscriptions"+path,{method:"POST",headers:{origin,"Content-Type":"application/json"},body:JSON.stringify(body)}));
assert.equal((await call({action:"sport-subscribe"})).status,400);assert.equal((await call({action:"access"})).status,400);assert.equal((await call({action:"unsubscribe"},"https://heartlandathleticsgroup.com","/unsubscribe")).status,403);
assert.equal((await call({action:"sport-catalog"},"https://example.com")).status,403);
assert.equal((await call({action:"sport-catalog",extra:true})).status,400);
assert.deepEqual(await (await call({action:"sport-catalog"})).json(),{catalog:[{code:"basketball",label:"Basketball"}]});assert.equal(queries.length,3);assert.equal(closes,3);
console.log("PASS: email-only hosted acceptance fixture verifies signature, disabled admission, exact catalog and no enrollment or provider path.");

for(const [handler,slug] of [[worker,"hag-gmail-worker"],[prefs,"hag-subscriptions"]]){const result=await handler(new Request("https://"+ref+".supabase.co/functions/v1/"+slug));assert.equal(result.status,503);assert.deepEqual(await result.json(),{ok:false,disabled:true});}
assert.equal(queries.length,3);console.log("PASS: existing dormant GET contract preserved without any additional database query.");

const unsigned=await worker(new Request("https://"+ref+".supabase.co/functions/v1/hag-gmail-worker",{method:"POST",headers:{"Content-Type":"application/json"},body:"{}"}));assert.equal(unsigned.status,503);assert.deepEqual(await unsigned.json(),{ok:false,disabled:true});assert.equal(queries.length,3);
console.log("PASS: existing unsigned POST disabled contract preserved; invalid signatures still rejected.");
