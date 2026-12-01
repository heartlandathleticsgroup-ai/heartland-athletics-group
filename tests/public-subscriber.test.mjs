import assert from "node:assert/strict";import {readFileSync} from "node:fs";import {envelope,createSignupClient,SIGNUP_RELEASE_ENABLED,SMS_RELEASE_ENABLED,SPORT_PREFERENCES_READY,SPORTS,UPDATE_TYPES,attachSignup} from "../subscribe/signup.mjs";import {CONSENT_VERSION,TOPICS} from "../subscribe/consent.mjs";
const read=p=>readFileSync(new URL("../"+p,import.meta.url),"utf8");assert.equal(SIGNUP_RELEASE_ENABLED,false);assert.equal(SMS_RELEASE_ENABLED,false);assert.equal(TOPICS.length,9);assert.equal(read("subscribe/consent.mjs"),read("release/gmail/runtime/consent.mjs"));assert.equal(read("preferences/consent.mjs"),read("subscribe/consent.mjs"));
const id="00000000-0000-4000-8000-000000000001",off={enabled:false,destination:"",topics:[],consent:false},email={enabled:true,destination:"test@example.com",topics:["gus-macker-local"],consent:true},sms={enabled:true,destination:"+12025550123",topics:["hag-announcements"],consent:true};const value={name:"Fixture",adult:true,email,sms:off};assert.equal(envelope(value,id).version,CONSENT_VERSION);assert.throws(()=>envelope({...value,adult:false},id));assert.throws(()=>envelope({...value,email:{...email,consent:false}},id));assert.throws(()=>envelope({...value,sms},id));assert.doesNotThrow(()=>envelope({...value,sms},id,{smsEnabled:true}));assert.throws(()=>envelope({...value,email:{...email,topics:[]}},id));assert.throws(()=>createSignupClient({mode:"release",request:async()=>{throw Error("Network");}}));let calls=0;const call=createSignupClient({mode:"isolated",request:async(url,o)=>{calls++;assert.match(url,/hag-subscriptions$/);assert.equal(o.credentials,"omit");assert.deepEqual(JSON.parse(o.body),envelope(value,id));return new Response(null,{status:202});}});assert.equal(await call(envelope(value,id)),true);assert.equal(calls,1);
for(const p of ["index.html","about/index.html","programs/index.html","enforcers/index.html","gus-macker/index.html","partners/index.html","recognition/index.html","contact/index.html"]){const html=read(p);for(const route of ["subscribe","preferences","privacy","terms","sms-terms"])assert.ok(html.includes('href="/'+route+'/"'),p+" "+route);}assert.match(read("subscribe/index.html"),/id="signup-fields" disabled/);assert.match(read("subscribe/index.html"),/form-action 'none'/);assert.match(read("preferences/preferences.mjs"),/PREFERENCE_RELEASE_ENABLED=false/);console.log("PASS: locked public entry points, shared consent validation, adult gate, independent channels, fixture-only transport and policy navigation");
assert.equal(SPORT_PREFERENCES_READY,false);
assert.equal(SPORTS.length,7);assert.equal(UPDATE_TYPES.length,9);assert.equal(SPORTS.at(-1)[0],"all-sports");
const markup=read("subscribe/index.html");
for(const id of ["subscriber-name","email-destination","sms-destination","subscribe-submit"])assert.match(markup,new RegExp('id="'+id+'"[^>]* disabled'));
const ordered=["step-info","step-sports","step-topics","step-channel","step-privacy"].map(id=>markup.indexOf('id="'+id+'"'));assert.ok(ordered.every((v,i)=>v>=0&&(i===0||v>ordered[i-1])));
class Node {constructor(){this.children=[];this.handlers={};this.checked=false;this.disabled=false;this.hidden=false;}append(...v){this.children.push(...v);}addEventListener(name,fn){const prior=this.handlers[name];this.handlers[name]=event=>{prior?.(event);return fn(event);};}change(){this.handlers.change?.();}}
const nodes=new Map(),doc={getElementById(id){if(!nodes.has(id))nodes.set(id,new Node());return nodes.get(id);},createElement(){return new Node();}};
const get=id=>doc.getElementById(id);attachSignup(doc);
const sports=get("sports-options").children.map(label=>label.children[0]);assert.equal(sports.length,7);assert.ok(sports.every(s=>!s.checked));
sports[0].checked=true;sports[0].change();sports[6].checked=true;sports[6].change();assert.ok(!sports[0].checked&&sports[6].checked);sports[1].checked=true;sports[1].change();assert.ok(sports[1].checked&&!sports[6].checked);
for(const c of ["email","sms"]){assert.ok(get(c+"-details").hidden);get(c+"-enabled").checked=true;get(c+"-enabled").change();assert.ok(!get(c+"-details").hidden&&get(c+"-destination").disabled);get(c+"-consent").checked=true;get(c+"-enabled").checked=false;get(c+"-enabled").change();assert.ok(get(c+"-details").hidden&&!get(c+"-consent").checked);}
assert.ok(get("subscriber-name").disabled&&get("subscribe-submit").disabled);let prevented=false;get("subscriber-form").handlers.submit({preventDefault(){prevented=true;}});assert.ok(prevented);
console.log("PASS: five-step single-page sport preference preview, no preselected consent, exclusive all-sports choice, dynamic channel fields and hard-disabled personal inputs and submission");

// Carrier review requirement; draft only. The live evidence probe remains non-enrolling.
assert.ok(read("privacy/index.html").includes("All the above categories exclude text messaging originator opt-in data and consent; this information won’t be shared with any third parties."));
assert.match(read("sms-terms/index.html"),/Message frequency varies/);
assert.match(read("sms-terms/index.html"),/Message and data rates may apply/);
assert.match(read("sms-terms/index.html"),/Carriers are not liable/);
assert.match(read("sms-terms/index.html"),/Reply HELP/);
assert.match(read("sms-terms/index.html"),/Reply STOP/);
console.log("PASS: unpublished carrier privacy wording and SMS terms disclosures");


// Exercise the unpublished production UI with an injected in-memory transport.
const activeNodes=new Map(),activeDoc={getElementById(id){if(!activeNodes.has(id))activeNodes.set(id,new Node());return activeNodes.get(id);},createElement(){return new Node();}};
const a=id=>activeDoc.getElementById(id);
let serial=0,failNext=true,submissions=[],finish=null;
const pendingCall=async payload=>{submissions.push(payload);if(failNext){failNext=false;throw Error("Synthetic uncertain response");}return new Promise(resolve=>{finish=resolve;});};
a("subscriber-form").reset=()=>{}; // JS must explicitly reset dynamically rendered controls.
attachSignup(activeDoc,{call:pendingCall,smsEnabled:true,randomId:()=>("00000000-0000-4000-8000-"+String(++serial).padStart(12,"0"))});
const sports2=a("sports-options").children.map(l=>l.children[0]),updates2=a("update-options").children.map(l=>l.children[0]);
const change=x=>{x.checked=true;x.change();};
a("subscriber-name").value="Synthetic Fixture";change(a("adult"));change(sports2[0]);change(updates2[0]);change(a("email-enabled"));a("email-destination").value="fixture@example.invalid";change(a("email-consent"));
a("email-destination").value="changed@example.invalid";a("email-destination").handlers.input();assert.equal(a("email-consent").checked,false);
change(a("email-consent"));a("adult").checked=false;a("adult").change();assert.equal(a("email-consent").checked,false);
change(a("adult"));change(a("email-consent"));
const custom=a("email-custom-options").children;const toggle=custom[0].children[0];change(toggle);assert.equal(a("email-consent").checked,false);assert.equal(custom[1].hidden,false);change(a("email-consent"));a("email-customize").open=true;
const submit=()=>a("subscriber-form").handlers.submit({preventDefault(){}});
await submit();assert.equal(submissions.length,1);assert.match(a("signup-error").textContent,/Unable/);assert.equal(a("email-consent").checked,true);
const inflight=submit();await submit();assert.equal(submissions.length,2);assert.equal(submissions[0].requestId,submissions[1].requestId);assert.equal(a("signup-fields").disabled,true);
finish(true);await inflight;assert.equal(a("signup-fields").disabled,false);assert.equal(a("subscriber-name").value,"");assert.equal(a("adult").checked,false);
assert.ok([...sports2,...updates2].every(x=>!x.checked));
assert.equal(a("email-consent").checked,false);assert.equal(a("email-enabled").checked,false);assert.equal(a("email-destination").value,"");assert.equal(a("email-details").hidden,true);assert.equal(a("email-customize").open,false);assert.equal(toggle.checked,false);assert.ok(custom[1].hidden&&custom[2].hidden);
assert.ok([...custom[1].children,...custom[2].children].every(l=>!l.children[0].checked));
assert.match(a("release-status").textContent,/Request received/);
a("subscriber-form").handlers.input();assert.doesNotMatch(a("release-status").textContent,/Request received/);
console.log("PASS: draft signup destination/adult consent invalidation, same-ID uncertain retry, concurrent-submit refusal and complete dynamic reset");


// Standard unsubscribe remains an explicit button action. A one-use link with
// an ambiguous response must not appear usable again or silently retry.
import {attachSportPreferences} from "../preferences/preferences.mjs";
for(const scenario of ["ambiguous-redeem","ambiguous-edit","unsubscribe"]){
 const map=new Map(),doc2={getElementById(id){if(!map.has(id))map.set(id,new Node());return map.get(id);},createElement(){return new Node();},querySelectorAll(){return [];}};
 const n=id=>doc2.getElementById(id);for(const id of ["edit","redeem","new-consent"])n(id).hidden=true;
 for(const id of ["sports","topics"])n(id).replaceChildren=function(){this.children=[];};
 n("edit-heading").focus=()=>{};
 const actions=[];
 await attachSportPreferences(doc2,{link:{purpose:scenario==="unsubscribe"?"unsubscribe":"manage",token:"a".repeat(64)},call:async payload=>{
   actions.push(payload.action);
   if(scenario==="ambiguous-redeem")throw Error("Uncertain result");
   if(payload.action==="unsubscribe")return {ok:true};
   if(payload.action==="sport-manage")return {ok:true,channel:"email",sports:["basketball"],updates:["general"],status:"active",suppressed:false,editToken:"b".repeat(64)};
   if(payload.action==="sport-catalog")return {catalog:[{code:"basketball",label:"Basketball"}]};
   if(payload.action==="sport-edit")throw Error("Uncertain result");
   throw Error("Unexpected action");
 }});
 assert.deepEqual(actions,[]); // merely opening a link never redeems it
 n("redeem-button").handlers.click();await new Promise(r=>setImmediate(r));
 assert.equal(n("redeem").hidden,true);
 if(scenario==="ambiguous-edit"){assert.equal(n("edit").hidden,false);n("save").handlers.click();await new Promise(r=>setImmediate(r));assert.equal(n("edit").hidden,true);assert.match(n("error").textContent,/could not confirm whether/);assert.equal(n("adult").checked,false);assert.equal(n("consent").checked,false);assert.deepEqual(n("sports").children,[]);n("save").handlers.click();await new Promise(r=>setImmediate(r));assert.equal(actions.filter(x=>x==="sport-edit").length,1);}
 else if(scenario==="ambiguous-redeem"){assert.match(n("error").textContent,/could not confirm/);n("redeem-button").handlers.click();await new Promise(r=>setImmediate(r));assert.deepEqual(actions,["sport-manage"]);}
 else {assert.deepEqual(actions,["unsubscribe"]);assert.match(n("status").textContent,/Unsubscribe completed/);}
}
console.log("PASS: explicit standard unsubscribe and one-use preference recovery after ambiguous transport; no silent replay");


// Active public catalog contract and non-destructive removal of retired interests.
import {parsePublicSportCatalog} from "../subscribe/sport-contract.mjs";
assert.deepEqual(parsePublicSportCatalog([{code:"basketball",label:"Basketball"}]),[["basketball","Basketball"]]);
assert.deepEqual(parsePublicSportCatalog([]),[]);
for(const bad of [null,[null],[{code:"all-sports",label:"Reserved"}],[{code:"Basketball",label:"Bad"}],[{code:"basketball",label:" "}],[{code:"basketball",label:"a".repeat(81)}],[{code:"basketball",label:"Bad\nLabel"}],[{code:"basketball",label:"A"},{code:"basketball",label:"B"}]])assert.throws(()=>parsePublicSportCatalog(bad));
for(const malformed of [false,true]){
 const map=new Map(),d={getElementById(id){if(!map.has(id))map.set(id,new Node());return map.get(id);},createElement(){return new Node();},querySelectorAll(){return [];}};
 const n=id=>d.getElementById(id);n("edit").hidden=true;n("redeem").hidden=true;n("new-consent").hidden=true;
 for(const id of ["sports","topics"])n(id).replaceChildren=function(){this.children=[];};
 n("edit-heading").focus=()=>{};const edits=[];
 await attachSportPreferences(d,{link:{purpose:"manage",token:"a".repeat(64)},call:async p=>{
  if(p.action==="sport-manage")return {ok:true,channel:"email",sports:["basketball","retired-sport"],updates:["general"],status:"active",suppressed:false,editToken:"b".repeat(64)};
  if(p.action==="sport-catalog")return {catalog:malformed?[{code:"all-sports",label:"Invalid reserved code"}]:[{code:"basketball",label:"Basketball"}]};
  if(p.action==="sport-edit"){edits.push(p);return {ok:true};}throw Error("Unexpected");
 }});
 n("redeem-button").handlers.click();await new Promise(r=>setImmediate(r));
 if(malformed){assert.equal(n("edit").hidden,true);assert.match(n("error").textContent,/Request a new secure link/);continue;}
 assert.equal(n("edit").hidden,false);
 n("save").handlers.click();await new Promise(r=>setImmediate(r));assert.equal(edits.length,0);assert.match(n("error").textContent,/Remove retired sports/);
 const retired=n("sports").children.map(l=>l.children[0]).find(x=>x.value==="retired-sport");retired.checked=false;retired.change();
 n("save").handlers.click();await new Promise(r=>setImmediate(r));assert.equal(edits.length,1);assert.deepEqual(edits[0].sports,["basketball"]);assert.equal(edits[0].consent,false);
}
console.log("PASS: invalid or duplicate public catalog rejected, retired interests removed without new consent, no invalid edit submitted");
