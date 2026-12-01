import assert from "node:assert/strict";
import {attachEmailOptout} from "../admin/email-optout.mjs";
class Node{constructor(){this.value="";this.checked=false;this.disabled=false;this.textContent="";this.events={}}addEventListener(n,fn){this.events[n]=fn}}
const nodes=Object.fromEntries(["address","confirm","submit","status"].map(n=>[n,new Node()]));
const root={querySelector:()=>({querySelector:s=>nodes[s.slice("[data-email-optout-".length,-1)]})};
let allowed=true,calls=0,resolve;
const x=attachEmailOptout(root,{allowed:()=>allowed,withdraw:async value=>{assert.equal(value,"owner@example.com");calls++;return await new Promise(r=>resolve=r);}});
nodes.address.value="Owner@example.com";await nodes.submit.events.click();assert.equal(calls,0);
nodes.confirm.checked=true;const first=nodes.submit.events.click();assert.equal(calls,1);assert.equal(nodes.address.disabled,true);await nodes.submit.events.click();assert.equal(calls,1);resolve({ok:true,matched:true});await first;assert.equal(nodes.address.value,"");assert.match(nodes.status.textContent,/withdrawal recorded/);
nodes.address.value="owner@example.com";nodes.confirm.checked=true;const second=nodes.submit.events.click();allowed=false;x.clear();resolve({ok:true});await second;assert.equal(nodes.status.textContent,"");assert.equal(nodes.address.value,"");
console.log("PASS: manual email opt-out requires verified admin and explicit withdrawal, prevents overlap and clears private data on lock.");
