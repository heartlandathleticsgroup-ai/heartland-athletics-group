import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {SMS_CANARY_UI_ENABLED,validCanaryTickets,createCanaryAcceptance,attachSmsCanaryAcceptance} from "../admin/sms-canary-acceptance.mjs";
assert.equal(SMS_CANARY_UI_ENABLED,true);
const f="cafe0001-0000-4000-8000-000000000002",s="cafe0000-0000-4000-8000-000000000003";
assert.equal(validCanaryTickets(f,s),true);
for(const bad of ["",s,"cafe0001-0000-1000-8000-000000000002","cafe0001-0000-4000-0000-000000000002",f+" "])assert.equal(validCanaryTickets(bad,s),false);
assert.equal(validCanaryTickets(f,"cafe0000-0000-4000-8000-000000000001"),false);
let checks=0,calls=[],allowed=true;const opts={allowed:()=>allowed,diagnostic:async()=>{checks++;return true;},invoke:async(id,signal)=>{assert.equal(signal.aborted,false);calls.push(id);const statuses=[403,409,403,200,403];const status=statuses[calls.length-1];return new Response(JSON.stringify({passed:status===200}),{status});}};
const locked=createCanaryAcceptance({...opts,enabled:false});assert.equal(await locked.ready(),false);assert.equal(await locked.run(f,s),false);assert.equal(checks,0);assert.deepEqual(calls,[]);
assert.doesNotThrow(()=>attachSmsCanaryAcceptance(null,{enabled:false}).clear());
const api=createCanaryAcceptance({...opts,enabled:true});
assert.equal(await api.run(f,s),false);assert.equal(await api.ready(),true);
const outputs=[];assert.equal(await api.run(f,s,x=>outputs.push(x)),true);
assert.deepEqual(calls,["cafe0000-0000-4000-8000-000000000001",f,f,s,s]);
assert.deepEqual(outputs.map(x=>[x.status,x.passed,x.ok]),[[403,false,true],[409,false,true],[403,false,true],[200,true,true],[403,false,true]]);
assert.equal(JSON.stringify(outputs).includes(f),false);assert.equal(await api.run(f,s),false);
const denied=createCanaryAcceptance({...opts,enabled:true,diagnostic:async()=>false});assert.equal(await denied.ready(),false);assert.equal(await denied.run(f,s),false);
const bad=createCanaryAcceptance({...opts,enabled:true,invoke:async()=>new Response(JSON.stringify({passed:false,detail:"sensitive fixture"}),{status:403})});assert.equal(await bad.ready(),true);const sanitized=[];assert.equal(await bad.run(f,s,x=>sanitized.push(x)),false);assert.deepEqual(sanitized.map(x=>[x.status,x.passed,x.ok]),[[403,null,false]]);
let sent=0;const revoke=createCanaryAcceptance({...opts,enabled:true,invoke:async()=>{sent++;allowed=false;return new Response('{"passed":false}',{status:403});}});assert.equal(await revoke.ready(),true);assert.equal(await revoke.run(f,s),false);assert.equal(sent,1);allowed=true;
let release;const concurrent=createCanaryAcceptance({...opts,enabled:true,invoke:async()=>new Promise(resolve=>{release=resolve;})});assert.equal(await concurrent.ready(),true);const pending=concurrent.run(f,s);assert.equal(await concurrent.run(f,s),false);concurrent.clear();release(new Response('{"passed":false}',{status:403}));assert.equal(await pending,false);assert.equal(concurrent.state(),"idle");
const source=readFileSync(new URL("../admin/auth.js",import.meta.url),"utf8");assert.match(source,/if\(SMS_CANARY_UI_ENABLED\)smsCanary=attachSmsCanaryAcceptance/);assert.match(source,/smsCanary\?\.clear\(\)/);assert.match(source,/busy=false;gmailControls\?\.refreshAccess\?\.\(\);smsCanary\?\.refreshAccess\?\.\(\)/);assert.match(source,/client\.rpc\("hag_sms_fixed_acceptance"\)/);assert.match(source,/BASE\+"\/functions\/v1\/hag-sms-vault-provision"/);
// Minimal DOM fixture: no global browser/session state or network.
class El{constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.value="";this.hidden=false;this.disabled=false;this.textContent="";}setAttribute(){}append(...xs){this.children.push(...xs);}prepend(x){this.children.unshift(x);}replaceChildren(){this.children=[];}addEventListener(k,v){this.listeners[k]=v;}async fire(k){await this.listeners[k]?.();}}
const root=new El("root");root.ownerDocument={createElement:t=>new El(t)};
const off=attachSmsCanaryAcceptance(root,{...opts,enabled:false});assert.equal(root.children.length,0);off.clear();
calls=[];const panel=attachSmsCanaryAcceptance(root,{...opts,enabled:true});const section=root.children[0],buttons=section.children.filter(x=>x.tag==="button"),inputs=section.children.filter(x=>x.tag==="label").map(x=>x.children[0]);assert.equal(buttons[1].disabled,true);
await buttons[0].fire("click");inputs[0].value=f;inputs[1].value=s;await inputs[1].fire("input");assert.equal(buttons[1].disabled,false);await buttons[1].fire("click");assert.equal(inputs[0].value,"");assert.equal(inputs[1].value,"");assert.equal(buttons[1].disabled,true);assert.equal(calls.length,5);panel.clear();assert.equal(section.children.find(x=>x.tag==="ol").children.length,0);
console.log("PASS: locked UI, readiness, synthetic-only validation, sanitized result sequence, denial, no retry, session loss, cancellation and clickable DOM fixture");
