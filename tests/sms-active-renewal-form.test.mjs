import assert from "node:assert/strict";
import {createHash,webcrypto} from "node:crypto";
import {createOwnerReconsent,parseConsentReview,attachOwnerReconsent} from "../admin/sms-owner-reconsent.mjs";
const now=Date.now(),prior={ok:true,action:"inspect-active",method:"00000000-0000-4000-8000-000000000001",revision:5,last4:"0123",sports:["basketball"],updates:["general"],evidenceKind:"active_expired_ack",priorRetained:true,stopRetained:false,withdrawn:false,stageAvailable:false};
let calls=[],ready=false,allowed=true;
const rpc=async(name,args)=>{assert.equal(name,"hag_sms_owner_reconsent");calls.push(args);if(args.p_action==="inspect")return {ok:false,reason:"hold"};if(args.p_action==="inspect-active")return {...prior,stageAvailable:ready};assert.equal(args.p_action,"stage-active");return {...prior,action:"stage-active",expiresAt:new Date(now+800000).toISOString()};};
assert.throws(()=>parseConsentReview({...prior,stopRetained:true}));
const api=createOwnerReconsent({mode:"isolated",allowed:()=>allowed,rpc,cryptoSource:webcrypto,clock:()=>now});
await api.inspect();await assert.rejects(api.stage({adult:true,consent:true,sports:["basketball"],updates:["general"]}));assert.equal(calls.length,2);
ready=true;await api.inspect();await assert.rejects(api.stage({adult:true,consent:false,sports:["basketball"],updates:["general"]}));await assert.rejects(api.stage({adult:true,consent:true,sports:["basketball"],updates:["enforcers"]}));
const result=await api.stage({adult:true,consent:true,sports:["basketball"],updates:["general"]});
assert.match(result.command,/^JOIN [a-f0-9]{24}$/);assert.equal(calls.at(-1).p_hash,createHash("sha256").update(result.command.slice(5)).digest("hex"));assert.ok(!JSON.stringify(calls).includes(result.command.slice(5)));await assert.rejects(api.stage({adult:true,consent:true,sports:["basketball"],updates:["general"]}));
class Node{constructor(){this.children=[];this.hidden=false;this.disabled=false;this.checked=false;this.listeners={};this.textContent="";}append(...x){this.children.push(...x);}prepend(...x){this.children.unshift(...x);}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}async click(){await this.listeners.click?.();}}
const panel=new Node();panel.ownerDocument={createElement:()=>new Node()};const control=attachOwnerReconsent(panel,{mode:"isolated",allowed:()=>allowed,rpc,cryptoSource:webcrypto,clock:()=>now});
ready=false;await panel.children[0].children[1].click();const fields=panel.children[0].children[3];assert.equal(fields.disabled,true);assert.equal(fields.children[5].children[0].checked,false);assert.equal(fields.children[6].children[0].checked,false);assert.match(fields.children[0].textContent,/expired confirmation stays cancelled/);assert.doesNotMatch(fields.children[0].textContent,/STOP remains active/);control.clear();
console.log("PASS: active renewal fallback, explicit consent, unchanged interests, closed hold and local hash");
