import assert from "node:assert/strict";
import {grantsFromRows,ORG,CAPABILITIES} from "../admin/staff-access.mjs";
import {STAFF_ACCESS_RELEASED} from "../admin/staff-access-release.mjs";
assert.equal(STAFF_ACCESS_RELEASED,false);
const g={capability:"work.view",scope_kind:"organization",scope_id:ORG};
assert.deepEqual(grantsFromRows([g,g]),[g]);assert.throws(()=>grantsFromRows([{...g,capability:"master"}]));assert.throws(()=>grantsFromRows([{...g,capability:"work.edit"}]));assert.throws(()=>grantsFromRows([{...g,capability:"finance.view"}]));
assert.equal(grantsFromRows([g,{...g,capability:"work.edit"}]).length,2);assert.equal(Object.keys(CAPABILITIES).length,5);
console.log("PASS: closed release, explicit supported permissions, scope constraints, no edit without view");
