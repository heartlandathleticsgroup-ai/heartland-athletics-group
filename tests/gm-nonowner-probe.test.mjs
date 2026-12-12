import assert from "node:assert/strict";import {probeNonowner} from "../admin/gm-nonowner-probe.mjs";
const approvedTestId="00000000-0000-4000-8000-000000000301",expectedMasterId="00000000-0000-4000-8000-000000000302";let calls=[],code="42501",id=approvedTestId;
const client={auth:{getUser:async()=>({data:{user:{id,is_anonymous:false,email_confirmed_at:"2026-12-11"}}})},rpc:async(name)=>{calls.push(name);return code?{error:{code,details:"SYNTHETIC_PRIVATE_BODY"}}:{data:{secret:"SYNTHETIC_PRIVATE_BODY"}};}};
const opts={client,approvedTestId,expectedMasterId};
let r=await probeNonowner(opts);assert.equal(r.ok,true);assert.equal(calls.length,3);assert(!JSON.stringify(r).includes("SYNTHETIC"));
calls=[];code="PGRST202";r=await probeNonowner(opts);assert.equal(r.ok,false);assert.equal(r.documentSnapshot,"unverified");assert.equal(calls.length,1);
calls=[];code=null;r=await probeNonowner(opts);assert.equal(r.ok,false);assert.equal(r.documentSnapshot,"unexpected-access");assert.equal(calls.length,1);assert(!JSON.stringify(r).includes("SYNTHETIC"));
calls=[];id=expectedMasterId;await assert.rejects(probeNonowner(opts));assert.equal(calls.length,0);
await assert.rejects(probeNonowner({...opts,approvedTestId:expectedMasterId}));console.log("PASS: fixed read-only nonowner probe, native identity check, exact denial, stop on unexpected access or missing RPC, no response disclosure");