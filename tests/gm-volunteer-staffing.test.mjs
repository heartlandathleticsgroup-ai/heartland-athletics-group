import assert from "node:assert/strict";
import {shiftMetrics} from "../admin/gus-macker-staffing.mjs";
const s=[{id:"a",capacity:5},{id:"b",capacity:2}];
const a=[{shift_id:"a",state:"assigned",headcount:2,attended:0,person_hours:0},{shift_id:"a",state:"completed",headcount:2,attended:1,person_hours:"3.50"},{shift_id:"a",state:"cancelled",headcount:1,attended:0,person_hours:0}];
assert.deepEqual(shiftMetrics(s,a),[{id:"a",capacity:5,reserved:4,open:1,attended:1,hours:3.5},{id:"b",capacity:2,reserved:0,open:2,attended:0,hours:0}]);console.log("PASS: capacity, cancelled assignments, attendance and person-hour arithmetic");
