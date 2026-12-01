import assert from "node:assert/strict";
import {createCampaignDeliveryFixture,disabledCampaignRuntime,CAMPAIGN_RUNTIME_UNLOCKED} from "../release/gmail/runtime/campaign-delivery-fixture.mjs";
const id=n=>"00000000-0000-4000-8000-"+String(n).padStart(12,"0");
const base={ticket:id(1),reviewId:id(2),methodId:id(3),revision:1,channel:"sms",destination:"+12025550123",body:"Registration is open."};
let ready=false,job=base,consent=true,providerApproved=false,budget=0,attempts=0,network=0,starts=0,seen=new Set(),finished=[];
const opts={mode:"isolated-acceptance",ready:async()=>ready&&providerApproved,
 claim:async()=>{if(!job||seen.has(job.ticket))return null;seen.add(job.ticket);return job;},
 start:async request=>{starts++;assert.equal(request.reviewId,job.reviewId);assert.equal(request.revision,job.revision);assert.equal(request.methodId,job.methodId);assert.ok(Object.isFrozen(request.message));if(!consent||!providerApproved||budget<request.message.units)return false;budget-=request.message.units;return true;},
 finish:async(ticket,outcome,receipt)=>{finished.push({ticket,outcome,receipt});return true;},
 deliverFixture:async message=>{attempts++;assert.equal(message.destination,job.destination);return {accepted:true,receipt:"synthetic_receipt"};}};
const run=createCampaignDeliveryFixture(opts);
assert.equal(CAMPAIGN_RUNTIME_UNLOCKED,false);
assert.equal(await disabledCampaignRuntime()(),"disabled");
assert.throws(()=>createCampaignDeliveryFixture({...opts,mode:"production"}));
assert.throws(()=>createCampaignDeliveryFixture({...opts,deliverFixture:globalThis.fetch}));
assert.equal(await run(),"disabled");ready=true;
assert.equal(await run(),"disabled");assert.equal(seen.size,0);
providerApproved=true;assert.equal(await run(),"cancelled");assert.equal(attempts,0);assert.equal(await run(),"empty");
job={...base,ticket:id(4)};budget=4;consent=false;
assert.equal(await run(),"cancelled");assert.equal(attempts,0);assert.equal(budget,4);
job={...base,ticket:id(5)};consent=true;
assert.equal(await run(),"accepted");assert.equal(budget,3);assert.equal(attempts,1);
assert.equal(await run(),"empty");
job={...base,ticket:id(6),body:"😀".repeat(700)};
assert.equal(await run(),"held");assert.equal(attempts,1);
job={...base,ticket:id(7)};
const ambiguous=createCampaignDeliveryFixture({...opts,deliverFixture:async()=>{attempts++;throw Error("Unknown provider outcome");}});
assert.equal(await ambiguous(),"held");assert.equal(await ambiguous(),"empty");assert.equal(budget,2);assert.equal(attempts,2);
job={...base,ticket:id(8),channel:"email",destination:"fixture@example.com",subject:"Announcement"};
const mail=createCampaignDeliveryFixture({...opts,deliverFixture:async m=>{assert.equal(m.previewOnly,true);assert.ok(m.body.includes("[Verified business mailing address]"));assert.ok(m.body.includes("[Unsubscribe]"));return {accepted:true,receipt:"fixture_only"};}});
assert.equal(await mail(),"accepted");assert.equal(budget,1);
job={...base,ticket:id(9),channel:"email",destination:"fixture@example.com",subject:"Subject\nBcc: bad@example.com"};
assert.equal(await mail(),"held");assert.equal(budget,1);
assert.equal(network,0);
assert.deepEqual(finished.map(x=>x.outcome),["cancelled","cancelled","accepted","held","held","accepted","held"]);
console.log("PASS: isolated campaign contract, pending-provider denial, final consent and budget fence, bounded message, ambiguous hold and email preview only");
