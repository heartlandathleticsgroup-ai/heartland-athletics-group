import assert from "node:assert/strict";
import {WORKSPACE_RELEASE_ENABLED,readArgs,writeArgs,parseWorkspace,writeAccepted,attachAdminWorkspace,summarizeActivity} from "../admin/workspace.mjs";
const id="00000000-0000-4000-8000-000000000020",req="00000000-0000-4000-8000-000000000021";
assert.equal(WORKSPACE_RELEASE_ENABLED,false);
assert.deepEqual(readArgs("consent"," Alpha ","email",50),{p_view:"consent",p_query:"Alpha",p_channel:"email",p_offset:50,p_id:null});
assert.deepEqual(readArgs("inquiry-history","",null,0,id),{p_view:"inquiry-history",p_query:"",p_channel:null,p_offset:0,p_id:id});
for(const a of [["constructor"],["contacts","a"],["contacts","abc","sms"],["suppressions","abc","email",1],["report","abc"],["health","",null,50],["inquiry-history","",null,0,"bad"],["consent","a\nb"]])assert.throws(()=>readArgs(...a));
const note=writeArgs("note",id,0," Fixture ",req,true);
assert.equal(note.p_text,"Fixture");
assert.equal(writeAccepted(note,{ok:true,id,request:req}),true);
assert.equal(writeAccepted(note,{ok:true,id,request:id}),false);
const assign=writeArgs("claim",id,1,"",null,true);
assert.equal(writeAccepted(assign,{ok:true,id,revision:2}),true);
assert.equal(writeAccepted(assign,{ok:true,id,revision:1}),false);
for(const a of [["claim",id,0,"text",null,true],["release",id,-1,"",null,true],["note",id,1,"text",req,true],["note",id,0,"",req,true],["note",id,0,"text",null,true],["label",id,0,"x".repeat(121),null,true],["label",id,0,"label",null,false]])assert.throws(()=>writeArgs(...a));
assert.equal(parseWorkspace("inquiries",{version:1,view:"inquiries",rows:[{id,revision:0,assignment:"unassigned"}]}).rows.length,1);
assert.throws(()=>parseWorkspace("inquiries",{version:1,view:"inquiries",rows:[{id,revision:0,assignment:"admin"}]}));
assert.throws(()=>parseWorkspace("contacts",{version:1,view:"contacts",rows:[{id,revision:0,internal_label:{}}]}));
assert.equal(parseWorkspace("consent",{version:1,view:"consent",rows:Array(51).fill({})}).more,true);
assert.throws(()=>parseWorkspace("consent",{version:1,view:"consent",rows:Array(52).fill({})}));
assert.throws(()=>parseWorkspace("report",{version:1,view:"report",rows:[]}));
const health={gmailEnabled:false,welcomeRecords:0,campaignRecords:0,campaignReviewRequired:0,activeEmailMethods:0,activeSmsMethods:0,unassignedOpenInquiries:0};
assert.deepEqual(parseWorkspace("health",{version:1,view:"health",health}),{health});
assert.throws(()=>parseWorkspace("health",{version:1,view:"health",health:{...health,welcomeRecords:-1}}));
assert.doesNotThrow(()=>attachAdminWorkspace({},{allowed:()=>false,rpc:()=>{throw Error("must not call")}}).clear());
// Minimal DOM fixture: no external packages, real data, network or persistence.
function node(tag="div"){return {tag,children:[],hidden:false,textContent:"",value:"",disabled:false,append(...a){this.children.push(...a)},replaceChildren(...a){this.children=a},setAttribute(){},addEventListener(k,f){this[k]=f}}}
const panel=node(),nav=node(),root={hidden:false,ownerDocument:{createElement:node},querySelector:s=>s.includes('"consent"')?panel:null,querySelectorAll:()=>[nav]};
let resolve,allowed=true,requests=0;
const ctl=attachAdminWorkspace(root,{enabled:true,allowed:()=>allowed,rpc:()=>{requests++;return new Promise(r=>resolve=r)}});
const box=panel.children[0],input=box.children[2].children[0],load=box.children.find(n=>n.textContent==="Load / search"),out=box.children.find(n=>n.className==="records");
input.value="Alpha";load.click();resolve({version:1,view:"consent",rows:[{display_name:"<img onerror=bad>"}]});await Promise.resolve();await Promise.resolve();
assert.equal(out.children[0].children[3].textContent,"<img onerror=bad>");
load.click();ctl.clear();allowed=false;resolve({version:1,view:"consent",rows:[{display_name:"private"}]});await Promise.resolve();await Promise.resolve();
assert.equal(out.children.length,0);assert.equal(input.value,"");load.click();assert.equal(requests,2);
console.log("PASS: workspace contracts, default lock, safe text and stale-session clearing");

const days=Array.from({length:30},(_,i)=>({day:new Date(Date.UTC(2026,10,i+1)).toISOString().slice(0,10),inquiries:1,sport_events:2}));
assert.equal(summarizeActivity(days).inquiries,30);assert.equal(summarizeActivity(days).sportEvents,60);assert.equal(summarizeActivity(days).weeks.length,5);assert.equal(summarizeActivity(days).weeks.at(-1).inquiries,2);assert.throws(()=>summarizeActivity([...days.slice(0,29),days[28]]));
