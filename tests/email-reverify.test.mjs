import assert from "node:assert/strict";
import {attachEmailPlanning} from "../admin/email-planning.mjs";
const nodes={};
function element(){
 return {value:"",children:[],dataset:{},listeners:{},addEventListener(k,f){this.listeners[k]=f;},querySelectorAll(){return []},replaceChildren(...items){this.children=items;this.value=items[0]?.value||"";},append(...items){this.children.push(...items)},focus(){this.focused=true;}};
}
const get=k=>nodes[k]??=element();
const panel={ownerDocument:{createElement:element},closest:()=>({hidden:false}),querySelector:s=>get(s.slice(11,-1))};
const button=element();button.dataset.module="email";
const root={hidden:false,querySelector:()=>panel,querySelectorAll:()=>[button]};
let fresh=0,ops=[],saved=0;
const api={save(){saved++},overview:async()=>null,operations:async action=>{ops.push(action);return {ok:true,version:1,action,history:[],readiness:{ready:true,channelEnabled:true,releaseEnabled:true,dailyLimit:80,monthlyLimit:2400,expiresAt:"2027-12-01T17:00:00Z"}}}};
const ui=attachEmailPlanning(root,{allowed:()=>true,api,windowSeconds:async()=>fresh,reverify:async()=>{fresh=290},publicSports:async()=>[{code:"basketball",label:"Basketball"}]});
const flush=()=>new Promise(r=>setImmediate(r));
button.listeners.click();await flush();
assert.equal(get("sport").children.length,2);
assert.match(get("window").textContent,/expired/);
get("subject").value="Keep my draft";get("sport").value="basketball";
get("save").listeners.click();await flush();assert.equal(saved,0);
get("verify").listeners.click();await flush();
assert.equal(get("subject").value,"Keep my draft");
assert.equal(get("sport").value,"basketball");
assert.match(get("window").textContent,/Verified/);
assert.deepEqual(ops,["status"]);assert.equal(get("send-now").disabled,true);
ui.clear();assert.equal(get("subject").value,"");
console.log("PASS expired session, sports, reverify, preserve draft, status only, clear on lock");