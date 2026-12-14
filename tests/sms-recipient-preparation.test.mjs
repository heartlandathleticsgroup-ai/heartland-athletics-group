import assert from "node:assert/strict";
import {ILLINOIS_POLICY,parseRecipientPreparation} from "../admin/sms-recipient-preparation.mjs";
assert.deepEqual(ILLINOIS_POLICY.weekdays,[1,2,3,4,5,6,7]);
assert.equal(ILLINOIS_POLICY.opens,"09:00");assert.equal(ILLINOIS_POLICY.closes,"19:00");assert.equal(ILLINOIS_POLICY.timezoneReviewDays,30);
const v={ok:true,freshAdmin:true,reviewMatches:1,timezonePrerequisites:0,currentIllinoisPolicyMatches:false,stagingAvailable:false,sendAuthorized:false};
assert.deepEqual(parseRecipientPreparation(v),{reviewMatches:1,timezonePrerequisites:0,currentIllinoisPolicyMatches:false});
for(const x of [{freshAdmin:false},{stagingAvailable:true},{sendAuthorized:true},{reviewMatches:-1},{timezonePrerequisites:"0"},{currentIllinoisPolicyMatches:undefined}])assert.throws(()=>parseRecipientPreparation({...v,...x}));
console.log("PASS: preparation-only status and seven-day proposal");
