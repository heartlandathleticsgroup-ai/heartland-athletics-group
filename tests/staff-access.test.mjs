import assert from "node:assert/strict";
import {grantsFromRows,ORG,CAPABILITIES} from "../admin/staff-access.mjs";
import {STAFF_ACCESS_RELEASED} from "../admin/staff-access-release.mjs";
assert.equal(STAFF_ACCESS_RELEASED,false);
const g={capability:"work.view",scope_kind:"organization",scope_id:ORG};
assert.deepEqual(grantsFromRows([g,g]),[g]);assert.throws(()=>grantsFromRows([{...g,capability:"master"}]));assert.throws(()=>grantsFromRows([{...g,capability:"work.edit"}]));assert.throws(()=>grantsFromRows([{...g,capability:"finance.view"}]));
assert.equal(grantsFromRows([g,{...g,capability:"work.edit"}]).length,2);assert.equal(Object.keys(CAPABILITIES).length,14);
console.log("PASS: closed release, explicit supported permissions, scope constraints, no edit without view");

import {deliverStaffInvitation} from "../release/staff-invite-handler.mjs";
import {STAFF_ENROLLMENT_RELEASED,STAFF_INVITATIONS_RELEASED} from "../admin/staff-access-release.mjs";
assert.equal(STAFF_ENROLLMENT_RELEASED,false);assert.equal(STAFF_INVITATIONS_RELEASED,false);
const id="00000000-0000-4000-8000-000000000101",attempt="00000000-0000-4000-8000-000000000102";
let calls=[],claimed=false,providerCalls=0;
const ownerRpc=async(action,p)=>{calls.push(action);if(action==="claim-invite-delivery"){if(claimed)throw Error();claimed=true;return {ok:true,record:{id,delivery_attempt:attempt,delivery_state:"claimed",email:"synthetic@example.invalid"}};}return {ok:true};};
const inviteUser=async()=>{providerCalls++;throw Error("Simulated unknown provider result");};
const args={id,ownerRpc,inviteUser,makeId:()=>attempt};
await assert.rejects(deliverStaffInvitation(args));assert.equal(providerCalls,0);
assert.equal((await deliverStaffInvitation({...args,releaseEnabled:true})).state,"uncertain");
await assert.rejects(deliverStaffInvitation({...args,releaseEnabled:true}));assert.equal(providerCalls,1);
assert.deepEqual(calls,["claim-invite-delivery","finish-invite-delivery","claim-invite-delivery"]);
assert.throws(()=>grantsFromRows([{...g,capability:"operations.edit",scope_kind:"event"}]));
console.log("PASS: invitation release fence, exact one-time reservation claim, uncertain provider result and no retry");

assert.throws(()=>grantsFromRows([{capability:"volunteers.assign",scope_kind:"event",scope_id:ORG}]));
assert.throws(()=>grantsFromRows([{capability:"finance.records",scope_kind:"event",scope_id:ORG}]));

import {STAFF_OWNER_PREVIEW_RELEASED} from "../admin/staff-access-release.mjs";assert.equal(STAFF_OWNER_PREVIEW_RELEASED,false);assert.throws(()=>grantsFromRows([{...g,capability:"website.view",scope_kind:"team"}]));
