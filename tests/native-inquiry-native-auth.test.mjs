import assert from "node:assert/strict";
import {createInquiryAuthExecutor} from "../release/inquiries/native-auth-client.mjs";
import {createHostedRestrictedInquiryExecutor} from "../release/inquiries/restricted-executor-candidate.mjs";
const fixture={HAG_PROJECT_PUBLISHABLE_KEY:"sb_publishable_fixture",HAG_INQUIRY_WORKER_MACHINE_EMAIL:"worker@example.invalid",HAG_INQUIRY_WORKER_MACHINE_PASSWORD:"fixture-only-".repeat(4)};
let auth=0,rpc=0,fail=false;
const request=async(url,init)=>{
 if(url.endsWith("grant_type=password")){auth++;assert.equal(init.headers.apikey,fixture.HAG_PROJECT_PUBLISHABLE_KEY);assert.equal(JSON.parse(init.body).email,fixture.HAG_INQUIRY_WORKER_MACHINE_EMAIL);return Response.json({access_token:"fixture.claims.signature",expires_in:3600});}
 rpc++;assert.ok(url.endsWith("/rest/v1/rpc/hag_native_inquiry_machine"));assert.equal(init.headers.Authorization,"Bearer fixture.claims.signature");const b=JSON.parse(init.body);assert.equal(b.p_lane,"worker");assert.equal(b.p_op,"claim");assert.deepEqual(b.p_args,[]);assert.ok(!init.body.includes("fixture-only"));
 return fail?new Response("",{status:503}):Response.json(null);
};
const ex=createInquiryAuthExecutor({mode:"isolated",kind:"worker",read:n=>fixture[n],request});
await assert.rejects(()=>ex("broker",[]));assert.equal(auth,0);assert.equal(await ex("claim",[]),null);assert.equal(await ex("claim",[]),null);assert.equal(auth,1);assert.equal(rpc,2);
fail=true;await assert.rejects(()=>ex("claim",[]));await assert.rejects(()=>ex("claim",[]));assert.equal(rpc,3);
assert.throws(()=>createInquiryAuthExecutor({mode:"hosted-review",kind:"worker",read:n=>fixture[n],request}));assert.throws(()=>createHostedRestrictedInquiryExecutor());
console.log("PASS: separate Auth transport, fixed operations, cached short-lived JWT, failure hold, no direct login");
