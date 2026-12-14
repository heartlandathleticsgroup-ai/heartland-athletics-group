import assert from "node:assert/strict";
import {attachRecipientTimezone} from "../admin/sms-recipient-timezone.mjs";
class Node{constructor(){this.children=[];this.value="";this.checked=false;this.disabled=false;this.listeners={};this.textContent="";}append(...n){this.children.push(...n);}prepend(...n){this.children.unshift(...n);}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}async fire(n){await this.listeners[n]?.();}}
const panel=new Node();panel.ownerDocument={createElement:()=>new Node()};
let calls=[],allowed=true;const control=attachRecipientTimezone(panel,{allowed:()=>allowed,save:async args=>{calls.push(args);return {ok:true,sendAuthorized:false,policyReviewed:false};}});
const box=panel.children[0],phone=box.children[2].children[0],state=box.children[4].children[0],attest=box.children[5].children[0],button=box.children[6],status=box.children[7];
assert.equal(attest.checked,false);phone.value="+12025550100";state.value="il";await button.fire("click");assert.equal(calls.length,0);
attest.checked=true;await phone.fire("input");assert.equal(attest.checked,false);
attest.checked=true;allowed=false;await button.fire("click");assert.equal(calls.length,0);allowed=true;
await button.fire("click");assert.deepEqual(calls,[{p_destination:"+12025550100",p_zone:"America/Chicago",p_jurisdiction:"IL",p_confirmed:true}]);assert.equal(phone.value,"");assert.match(status.textContent,/Sending is not authorized/);
control.clear();assert.equal(status.textContent,"");assert.equal(state.value,"");assert.equal(attest.checked,false);
let resolve;const panel2=new Node();panel2.ownerDocument=panel.ownerDocument;const delayed=attachRecipientTimezone(panel2,{allowed:()=>allowed,save:()=>new Promise(r=>resolve=r)});const b=panel2.children[0];b.children[2].children[0].value="+12025550100";b.children[4].children[0].value="IL";b.children[5].children[0].checked=true;const pending=b.children[6].fire("click");delayed.clear();resolve({ok:true,sendAuthorized:false,policyReviewed:true});await pending;assert.equal(b.children[7].textContent,"");
console.log("PASS: timezone form requires explicit attestation, existing RPC payload, no sending authority and stale response cleanup");
