import assert from "node:assert/strict";
import {parseSmsAuthorization} from "../admin/sms-authorization-readiness.mjs";
const snapshot={ok:true,freshAdmin:true,intake:false,enrollment:false,cycle:false,release:false,practical:false,machine:true,ack:false,campaign:false,inbound:true,receipts:true,campaignEnabled:false,campaignProviderReviewed:false,dailySegments:0,monthlySegments:0,recentTimezones:0,reviewedPolicies:0,confirmedCycles:0,legacyPending:0,cyclePending:0,attempts:0};
const v=parseSmsAuthorization(snapshot);assert.equal(v.flags.length,12);assert.equal(v.counts.length,8);assert.deepEqual(v.flags.find(x=>x[0]==="inbound"),["inbound",true]);
for(const changed of [{freshAdmin:false},{ok:false},{ack:undefined},{dailySegments:-1},{attempts:"0"},{recentTimezones:1.5}])assert.throws(()=>parseSmsAuthorization({...snapshot,...changed}));
assert.equal(Object.hasOwn(v,"sendAuthorized"),false);
console.log("PASS: status parsing, denial, incomplete data, no send authorization");
