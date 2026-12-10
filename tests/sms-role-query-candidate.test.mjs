import assert from "node:assert/strict";
import {createIsolatedRoleQuery,SMS_HOSTED_ADAPTER_UNLOCKED} from "../release/sms/role-query-candidate.mjs";
const commands=[];let wrong=false,transactions=0;
const transaction=async cb=>{transactions++;return cb(async(sql,args)=>{commands.push({sql,args});if(sql.startsWith("select session_user"))return {rows:[{login:wrong?"postgres":"hag_sms_inbound_login",capability:"hag_sms_inbound"}]};return {rows:[{value:true}]};});};
assert.equal(SMS_HOSTED_ADAPTER_UNLOCKED,false);
assert.throws(()=>createIsolatedRoleQuery({mode:"production",lane:"inbound",transaction}));
const query=createIsolatedRoleQuery({mode:"isolated-acceptance",lane:"inbound",transaction});
const sql="select hag_private.sms_inbound_event($1,$2,$3,$4,$5) as value",args=["SM"+"a".repeat(32),"+12025550123","stop",null,null];
await assert.rejects(query("select * from hag_private.hag_contacts",[]));assert.equal(transactions,0);
await assert.rejects(query("select hag_private.sms_webhook_receipt($1,$2,$3,$4) as value",args.slice(0,4)));assert.equal(transactions,0);
await assert.rejects(query(sql,[]));assert.equal(transactions,0);
wrong=true;await assert.rejects(query(sql,args));assert.ok(!commands.some(x=>x.sql===sql));
wrong=false;assert.deepEqual(await query(sql,args),{rows:[{value:true}]});
assert.equal(commands.at(-1).sql,sql);assert.deepEqual(commands.at(-1).args,args);
assert.ok(commands.some(x=>x.sql==="set local role hag_sms_inbound"));
console.log("PASS: isolated transaction role proof, exact SQL allowlist, no cross-lane or owner fallback");

const {createPinnedTransactionFixture}=await import("../release/sms/role-query-candidate.mjs");
const steps=[];let wrongRole=false,failCommit=false,connects=0;
const connect=async()=>{connects++;return {
 query:async(sql,args)=>{steps.push(sql);if(sql==="COMMIT"&&failCommit)throw Error("synthetic commit failure");if(sql.startsWith("select session_user"))return {rows:[{login:wrongRole?"postgres":"hag_sms_inbound_login",capability:"hag_sms_inbound"}]};return {rows:[{value:true}]};},
 release:async discard=>steps.push("release:"+discard)
};};
assert.throws(()=>createPinnedTransactionFixture({mode:"production",connect}));
const pinned=createPinnedTransactionFixture({mode:"isolated-acceptance",connect});
const pinnedQuery=createIsolatedRoleQuery({mode:"isolated-acceptance",lane:"inbound",transaction:pinned});
assert.deepEqual(await pinnedQuery(sql,args),{rows:[{value:true}]});
assert.equal(steps[0],"BEGIN");assert.deepEqual(steps.slice(-2),["COMMIT","release:false"]);
steps.length=0;wrongRole=true;await assert.rejects(pinnedQuery(sql,args));assert.ok(!steps.includes(sql));assert.deepEqual(steps.slice(-2),["ROLLBACK","release:true"]);
steps.length=0;wrongRole=false;failCommit=true;await assert.rejects(pinnedQuery(sql,args),/outcome uncertain/);assert.deepEqual(steps.slice(-3),["COMMIT","ROLLBACK","release:true"]);assert.equal(connects,3);
failCommit=false;let escaped;await pinned(async q=>{escaped=q;});await assert.rejects(escaped("select 1",[]),/closed/);
console.log("PASS: pinned transaction, role mismatch rollback, ambiguous commit discard and no retry");
