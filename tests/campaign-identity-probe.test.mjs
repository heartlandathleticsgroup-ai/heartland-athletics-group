import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {CAMPAIGN_PUBLIC_URL,CAMPAIGN_HOSTED_URL,campaignRouteMatches} from "../release/gmail/runtime/campaign-route.mjs";
import {createIdentityProbe,probeRequestReason} from "../release/gmail/runtime/campaign-identity-probe.mjs";
import {campaignRestrictedStatement} from "../release/gmail/runtime/campaign-restricted-driver-candidate.mjs";
const id="00000000-0000-4000-8000-000000000001",proof="a".repeat(64),hash=createHash("sha256").update(proof).digest("hex");
const values={HAG_DATABASE_CA_PEM:"-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----",HAG_CAMPAIGN_EMAIL_DATABASE_URL:"postgresql://hag_campaign_email_login.unrqbfngcgvqnytxbtgj:fixture@aws-0-us-east-2.pooler.supabase.com:6543/postgres",HAG_CAMPAIGN_BROKER_DATABASE_URL:"postgresql://hag_campaign_broker_login.unrqbfngcgvqnytxbtgj:fixture@aws-0-us-east-2.pooler.supabase.com:6543/postgres"};
let consumed=false,completed=false,reads=0,clock=1000,closed=0;
const postgres=opts=>{const role=opts.username.split(".")[0].replace(/_login$/,"");return {begin:async fn=>fn({unsafe:async(q,args)=>{
 if(q.startsWith("SET LOCAL"))return [];
 if(q.startsWith("select current_user"))return [{role,login:role+"_login",narrow:true}];
 if(q.includes("identity_probe_redeem")){assert.equal(role,"hag_campaign_email");assert.deepEqual(args,[id,proof]);const v=!consumed;consumed=true;return [{value:v}];}
 if(q.includes("email_ready"))return [{value:false}];
 if(q.includes("broker_read")){assert.equal(role,"hag_campaign_broker");return [{value:null}];}
 if(q.includes("identity_probe_complete")){assert.equal(role,"hag_campaign_broker");completed=true;return [{value:true}];}
 throw Error("Unexpected capability");
 }}),end:async()=>{closed++;}};};
const handler=createIdentityProbe({postgres,read:n=>{reads++;return values[n]},expectedHash:hash,expiresAt:2000,clock:()=>clock});
const req=(p=proof,body="{}",headers={})=>new Request("https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email",{method:"POST",headers:{"x-hag-acceptance-nonce":id,"x-hag-acceptance-proof":p,...headers},body});
const opts={expectedHash:hash,expiresAt:2000,clock:()=>clock};
assert.equal(probeRequestReason(req(),opts),"request-valid");
const hostedReq=()=>new Request(CAMPAIGN_HOSTED_URL,{method:"POST",headers:{"x-hag-acceptance-nonce":id,"x-hag-acceptance-proof":proof},body:"{}"});
assert.equal(probeRequestReason(hostedReq(),opts),"url-mismatch");
assert.equal(probeRequestReason(hostedReq(),{...opts,hostedRoute:true}),"request-valid");
assert.equal(probeRequestReason(req(),{...opts,hostedRoute:true}),"url-mismatch");
for(const url of [CAMPAIGN_HOSTED_URL+"/",CAMPAIGN_HOSTED_URL+"?x=1",CAMPAIGN_HOSTED_URL.replace("http:","https:"),CAMPAIGN_HOSTED_URL.replace("supabase.co","example.com"),CAMPAIGN_PUBLIC_URL])assert.equal(campaignRouteMatches(url,true),false);
assert.equal(probeRequestReason(req("b".repeat(64)),opts),"proof-mismatch");
assert.equal(probeRequestReason(req("short"),opts),"proof-format");
assert.equal(probeRequestReason(req(proof,"{}",{"x-hag-acceptance-nonce":"bad"}),opts),"nonce-invalid");
assert.equal(probeRequestReason(req(proof,"{}",{"content-encoding":"gzip"}),opts),"encoding-present");
assert.equal(probeRequestReason(req(proof,"{}",{origin:"https://example.com"}),opts),"origin-present");
assert.equal(probeRequestReason(req(proof,"{}",{"x-hag-signature":"fixture"}),opts),"conflicting-auth");
assert.equal(probeRequestReason(new Request(req().url+"/"),opts),"url-mismatch");
assert.equal(probeRequestReason(new Request(req().url),opts),"method-mismatch");
assert.equal(probeRequestReason(req(),{...opts,clock:()=>2000}),"expired");
assert.equal((await handler(req("b".repeat(64)))).status,403);assert.equal((await handler(req(proof,'{"send":true}'))).status,400);assert.equal((await handler(req(proof,"{}",{origin:"https://example.com"}))).status,403);assert.equal(reads,0);
assert.equal((await handler(req())).status,204);assert.ok(completed);assert.equal(closed,2);assert.equal((await handler(req())).status,403);
clock=2000;assert.equal((await handler(req())).status,403);
clock=1000;consumed=false;completed=false;
const hostedHandler=createIdentityProbe({postgres,read:n=>values[n],expectedHash:hash,expiresAt:2000,clock:()=>clock,hostedRoute:true});
assert.equal((await hostedHandler(req())).status,403);
assert.equal((await hostedHandler(hostedReq())).status,204);assert.equal(completed,true);
assert.equal((await hostedHandler(hostedReq())).status,403);
assert.throws(()=>campaignRestrictedStatement("email","select hag_private.email_campaign_identity_probe_redeem($1::uuid,$2) as value",[id,proof]));
assert.throws(()=>campaignRestrictedStatement("email","select hag_private.campaign_signed_claim($1,$2::uuid,$3::bigint) as value",["email",id,1],true));
console.log("PASS: acceptance-only identity path, proof/hash/deadline, replay, broker denial, no send capability");
