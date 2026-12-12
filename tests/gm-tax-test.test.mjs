import assert from "node:assert/strict";import {TAX_TEST_RELEASED,E,D,B,P,PDF,runTaxTest,readinessSummary} from "../admin/gm-tax-test.mjs";assert.equal(TAX_TEST_RELEASED,false);assert.equal(PDF.length,627);
let calls=[],state="pending",rev=1,stored,revoked=false;
const response=()=>({ok:true,id:D,bucket:B,path:P,revision:rev,state});
const control=async a=>{calls.push(a.p_action);if(a.p_action==="begin")return {...response(),missingCustodyDenied:true};if(a.p_action==="revoke"){revoked=true;return {ok:true,revoked:true,denied:true};}return {ok:true,closed:true};};
const rpc=async a=>{assert.equal(a.p_event,E);assert.equal(a.p_data.id,D);assert.equal(a.p_data.revision,rev);calls.push(a.p_action);if(a.p_action==="archive"){rev++;state="archived";}if(a.p_action==="finalize"||a.p_action==="restore"){rev++;state="ready";}return response();};
const upload=async(b,p,f)=>{assert.equal(b,B);assert.equal(p,P);stored=f;};const download=async(b,p)=>{assert.equal(b,B);assert.equal(p,P);if(revoked)throw {statusCode:"403"};return stored;};const report=()=>{};
assert.deepEqual(await runTaxTest({control,rpc,upload,download,allowed:()=>true,report}),{ok:true});assert.deepEqual(calls,["begin","finalize","download","archive","restore","download","revoke","close"]);
assert(readinessSummary({ok:true,librariesClosed:true,businessDocuments:0,taxDocuments:0,pendingDocuments:0}).includes("NOT ACCEPTED"));
state="pending";rev=1;revoked=false;calls=[];await assert.rejects(runTaxTest({control,rpc,upload,download:async()=>new Blob(["wrong"]),allowed:()=>true,report}));assert.deepEqual(calls,["begin","finalize","download","close"]);console.log("PASS: isolated tax browser candidate, byte match and revocation, no false backup acceptance");
