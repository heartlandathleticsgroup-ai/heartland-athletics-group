import assert from "node:assert/strict";import {webcrypto} from "node:crypto";
import {mountCombinedOwner} from "../release/sms/isolated-release/combined-owner-mount.mjs";
class Node{constructor(){this.children=[];this.hidden=false;this.isConnected=true;this.disabled=false;this.checked=false;this.listeners={};this.textContent="";}append(...x){this.children.push(...x);}prepend(...x){this.children.unshift(...x);}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}async click(){await this.listeners.click?.();}}
let cb,clears=0,allowed=true,calls=[];
class Observer{constructor(f){cb=f;}observe(){}disconnect(){}}
const host=new Node();host.ownerDocument={createElement:()=>new Node()};
const prior={ok:true,action:"inspect-active",method:"00000000-0000-4000-8000-000000000001",revision:5,last4:"0123",sports:["basketball"],updates:["general"],evidenceKind:"active_expired_ack",priorRetained:true,stopRetained:false,withdrawn:false,stageAvailable:true};
const opts={host,allowed:()=>allowed,client:{rpc:async(n,a)=>{calls.push([n,a]);return a.p_action==="inspect"?{ok:false,reason:"hold"}:prior;}},data:x=>x,attachRecipientTimezone:()=>({clear:()=>clears++}),Observer,cryptoSource:webcrypto,clock:Date.now};
assert.throws(()=>mountCombinedOwner({...opts,mode:"owner"}));
const mounted=mountCombinedOwner({...opts,mode:"isolated"});const box=host.children[0];await box.children[1].click();assert.equal(calls.length,2);
const fields=box.children[3];assert.equal(fields.disabled,false);fields.children[7].children[0].checked=true;
host.hidden=true;cb();assert.equal(fields.children[7].children[0].checked,false);assert.equal(fields.disabled,true);assert.equal(clears,1);
await box.children[1].click();assert.equal(calls.length,2);host.hidden=false;allowed=false;await box.children[1].click();assert.equal(calls.length,2);mounted.dispose();assert.equal(clears,2);
console.log("PASS: PR142-derived owner mount, PR143 separate consent approval, hidden/auth loss and timezone clear");
