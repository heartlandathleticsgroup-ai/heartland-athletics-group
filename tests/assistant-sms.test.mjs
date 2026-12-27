import assert from "node:assert/strict";
import {answerQuestion} from "../assets/js/assistant-engine.mjs";
import {selectTopics,approvedSections,OPENINGS} from "../assets/js/assistant-public-topics.mjs";
for(const q of ["SMS","How do I get email or text alerts?","Basketball text alerts","Can I get Gus Macker texts?","Can I subscribe?"]){
 const a=answerQuestion(q);assert.equal(a.id,"subscribe",q);assert.match(a.answer,/JOIN text within 15 minutes/);assert.ok(a.links.some(l=>l[1]==="/subscribe/email/"));
}
assert.equal(answerQuestion("Stop texts").id,"preferences");
assert.equal(answerQuestion("SMS 217-555-0123").id,"private");
const sections=approvedSections({primary:"subscribe",optional:["preferences"]},{opening:Object.keys(OPENINGS)[0],include:["preferences"]});
assert.match(sections[0].answer,/QR code/);
console.log("PASS text enrollment, opt-out, private inputs and assistant sections");