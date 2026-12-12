import {acceptance} from "./administration-acceptance.mjs";
import {mountStaffOwner,mountStaffWorkspace,ORG} from "../admin/staff-access.mjs";
const host=document.querySelector("#host"),assert=(x,s)=>{if(!x)throw Error(s);},tick=()=>new Promise(r=>setTimeout(r,20));
const id="00000000-0000-4000-8000-000000000001",grant={capability:"work.view",scope_kind:"organization",scope_id:ORG};
const snapshot={ok:true,control:{released:true,lockdown:true,enrollment:false,locked_modules:[],revision:1},accounts:[{user_id:id,display_name:"Synthetic staff",email:"synthetic@example.invalid",state:"pending",role_label:"Staff member",grants:[],revision:1}],invitations:[],teams:[],events:[],removals:[],archived:[],activity:[]};
try{
 let calls=0;const dormant=mountStaffOwner(host,{allowed:()=>true,rpc:async()=>{calls++;return snapshot;}});assert(calls===0&&!host.querySelector("button"),"dormant owner UI exposed");dormant.clear();host.replaceChildren();
 const preview=mountStaffOwner(host,{allowed:()=>true,previewEnabled:true,rpc:async a=>{assert(a.p_action==="snapshot","Preview mutation");return {...snapshot,control:{...snapshot.control,released:false}};}});
 host.querySelector("button").click();await tick();assert(host.textContent.includes("delegated access locked")&&!host.textContent.includes("Approve access")&&host.querySelectorAll("button").length===1,"Dormant owner preview exposed mutations");preview.clear();host.replaceChildren();
 let permitted=true;const owner=mountStaffOwner(host,{allowed:()=>permitted,releaseEnabled:true,rpc:async a=>{calls++;assert(a.p_action==="snapshot","unexpected owner mutation");return snapshot;}});
 host.querySelector("button").click();await tick();assert(host.textContent.includes("Synthetic staff")&&host.textContent.includes("Approve access")&&host.textContent.includes("Removal approval queue"),"owner controls missing");
 owner.clear();assert(!host.textContent.includes("Synthetic staff"),"owner clear retained records");host.replaceChildren();
 let resolve;const staff=mountStaffWorkspace(host,{allowed:()=>permitted,rpc:a=>{calls++;return new Promise(r=>{resolve=r;});}});
 host.querySelector("button").click();await tick();permitted=false;staff.clear();resolve({ok:true,grants:[grant]});await tick();assert(!host.textContent.includes("View assigned workspace"),"stale staff response exposed");host.replaceChildren();
 permitted=true;const workspace=mountStaffWorkspace(host,{allowed:()=>permitted,rpc:async a=>a.p_action==="grants"?{ok:true,grants:[grant]}:{ok:true,items:[{id,revision:1,title:"Synthetic read only",note:"Synthetic",state:"todo"}]}});
 host.querySelector("button").click();await tick();[...host.querySelectorAll("button")].find(x=>x.textContent.includes("View assigned workspace")).click();await tick();assert(host.textContent.includes("Synthetic read only")&&!host.textContent.includes("Save work item")&&!host.textContent.includes("Request archive approval"),"read-only controls leak");workspace.clear();assert(!host.textContent.includes("Synthetic read only"),"private record retained");
 await acceptance(host,assert,tick);
 document.querySelector("#result").textContent="PASS_STAFF_BROWSER";
}catch(e){document.querySelector("#result").textContent="FAIL "+e.message;}
