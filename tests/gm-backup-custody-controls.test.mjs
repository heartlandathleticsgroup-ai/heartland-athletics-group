import assert from "node:assert/strict";import {CUSTODY_CONTROL_RELEASED,custodyDecision,mountBackupStaging,mountCustodyControls} from "../admin/gm-backup-custody-controls.mjs";
assert.equal(CUSTODY_CONTROL_RELEASED,false);assert.throws(()=>mountBackupStaging(null,{}));assert.throws(()=>mountCustodyControls(null,{}));
const s={ok:true,revision:1,assigned:false,assignmentEnabled:false,taxLibraryEnabled:false};
assert.throws(()=>custodyDecision(s,"assign","reason"));assert.throws(()=>custodyDecision({...s,assignmentEnabled:true,taxLibraryEnabled:true},"assign","reason"));
assert.deepEqual(custodyDecision({...s,assignmentEnabled:true},"assign"," reason "),{p_action:"assign",p_data:{confirm:true,revision:1,reason:"reason"}});
assert.deepEqual(custodyDecision({...s,assigned:true},"revoke","reason"),{p_action:"revoke",p_data:{confirm:true,revision:1,reason:"reason"}});
assert.throws(()=>custodyDecision({...s,assigned:true},"revoke"," "));assert.throws(()=>custodyDecision({...s,revision:"1",assigned:true},"revoke","reason"));
console.log("PASS: unmounted source locks and fixed revision-scoped owner custody decisions");
