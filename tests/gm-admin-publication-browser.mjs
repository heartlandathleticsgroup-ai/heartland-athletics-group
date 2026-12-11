import {attachGusMacker,EVENT,TABS} from "../admin/gus-macker.mjs";
import {GM_DOCUMENTS_RELEASED,GM_PUBLIC_VOLUNTEERS_RELEASED} from "../admin/gus-macker-release.mjs";
import {selectModule} from "../admin/dashboard.mjs";
const result=document.getElementById("result"),root=document.getElementById("authorized-panel");
const assert=(ok,msg)=>{if(!ok)throw Error(msg);};const tick=()=>new Promise(r=>setTimeout(r,20));
if(!location.search){
 const pending=new Map();addEventListener("message",e=>{const v=pending.get(e.data?.name);if(e.origin!==location.origin||!v||v.frame.contentWindow!==e.source)return;if(!e.data.ok){result.textContent="FAIL "+e.data.name+" "+e.data.error;return;}v.done=true;if([...pending.values()].every(x=>x.done)&&!result.textContent.startsWith("FAIL"))result.textContent="PASS_DESKTOP_MOBILE";});
 for(const [name,width] of [["desktop",1280],["mobile",375]]){const frame=document.createElement("iframe");frame.width=String(width);frame.height="850";frame.title=name;pending.set(name,{frame,done:false});frame.src="?"+name;document.body.append(frame);}
}else{
 const name=location.search.slice(1);try{
 let authorized=false,calls=0,delayed=null,hold=false;const today="2026-12-10";
 const snap={ok:true,version:1,finance_schema:3,event:EVENT,today,sponsors:[{id:"00000000-0000-4000-8000-000000000201",event_id:EVENT,name:"Synthetic sponsor",kind:"sponsor",state:"confirmed",cash_cents:500000,in_kind_cents:0,unallocated_cents:100000,revision:1}],invoices:[{id:"00000000-0000-4000-8000-000000000202",event_id:EVENT,sponsor_id:"00000000-0000-4000-8000-000000000201",invoice_no:"SYN-1",amount_cents:500000,due_on:"2027-01-01",sent_on:null}],payments:[{id:"00000000-0000-4000-8000-000000000203",event_id:EVENT,invoice_id:"00000000-0000-4000-8000-000000000202",amount_cents:100000,received_on:null,deposited_on:null,reference:"Synthetic source",receipt_evidence:"Synthetic confirmation"}],budget:[]};
 const rpc=async a=>{assert(a.p_action==="snapshot"&&a.p_event===EVENT&&Object.keys(a.p_data).length===0,"unexpected mutation or private payload");calls++;if(hold)return await new Promise(resolve=>delayed=resolve);return snap;};
 const volunteerRpc=async a=>{assert(a.p_action==="snapshot","campaign mutation");return {ok:true,event:EVENT,campaign:{enabled:false,opens_at:null,closes_at:"2027-05-31T05:00:00Z",revision:1},open:false,rows:[]};};
 const forbidden=()=>{throw Error("locked document transport accessed");};
 const gm=attachGusMacker(root,{allowed:()=>authorized,rpc,volunteerRpc,documentRpc:forbidden,documentUpload:forbidden,documentDownload:forbidden});
 const panel=document.getElementById("module-gus-macker"),nav=root.querySelector(".module-nav"),load=panel.querySelector("[data-gm-root] button");
 assert(root.hidden&&panel.hidden,"initial visibility");load.click();await tick();assert(calls===0,"unauthorized request");
 authorized=true;root.hidden=false;await tick();assert(selectModule(root,"gus-macker"),"navigation");await tick();assert(!panel.hidden,"module not selected");
 assert(nav.getBoundingClientRect().bottom<=panel.getBoundingClientRect().top+1,"navigation not above module");
 assert(document.documentElement.scrollWidth<=innerWidth+2,"horizontal page overflow");
 load.click();await tick();assert(calls===1,"snapshot not loaded");
 const tab=t=>[...panel.querySelectorAll(".gm-tabs button")].find(x=>x.textContent===t);
 assert(panel.querySelectorAll(".gm-tabs button").length===TABS.length,"missing tabs");
 assert(!GM_DOCUMENTS_RELEASED&&!GM_PUBLIC_VOLUNTEERS_RELEASED,"release lock");
 tab("Documents").click();assert(panel.textContent.includes("Document Center — not yet enabled")&&!panel.querySelector('input[type=file]'),"document lock UI");
 tab("Volunteers & staffing").click();[...panel.querySelectorAll("button")].find(x=>x.textContent==="Load / refresh volunteer records").click();await tick();assert(panel.textContent.includes("Public campaign controls are locked")&&!panel.textContent.includes("Save campaign settings"),"campaign lock UI");
 tab("Sponsorships").click();assert(panel.textContent.includes("New sponsor / grant")&&panel.textContent.includes("Confirmed value awaiting allocation"),"sponsor allocation form missing");
 tab("Invoices & payments").click();assert(panel.textContent.includes("Record invoice with installment schedule"),"installment form missing");const add=[...panel.querySelectorAll("button")].find(x=>x.textContent==="Add installment");add.click();assert(panel.textContent.match(/Installment amount/g)?.length===2,"second installment missing");assert(panel.textContent.includes("Record confirmed receipt — date unknown")&&panel.textContent.includes("Blocked until receipt date verified"),"undated receipt controls missing");assert(![...panel.querySelectorAll("button")].some(x=>x.textContent==="Record deposit today"),"undated deposit available");[...panel.querySelectorAll("button")].find(x=>x.textContent==="Resolve verified receipt date").click();assert(panel.textContent.includes("Source evidence reference"),"receipt date evidence form missing");
 tab("Reporting").click();const choose=panel.querySelector('input[type=file]');assert(choose,"local migration review unavailable");
 const pkg={version:"7",event_id:EVENT,candidate_records:{sponsors:[{id:"00000000-0000-4000-8000-000000000301",event_id:EVENT,name:"Synthetic migration",kind:"sponsor",state:"confirmed",cash_cents:50000,in_kind_cents:0,revision:0}],invoices:[],payments:[],budget:[]},proposed_first_batch:{candidate_ids:["00000000-0000-4000-8000-000000000301"]}};
 const transfer=new DataTransfer();transfer.items.add(new File([JSON.stringify(pkg)],"synthetic.json",{type:"application/json"}));choose.files=transfer.files;choose.dispatchEvent(new Event("change"));await tick();await tick();
 const pre=[...panel.querySelectorAll("button")].find(x=>x.textContent==="Fresh authenticated preflight");assert(!pre.disabled,"file not parsed");const beforeCalls=calls;pre.click();await tick();assert(calls===beforeCalls+1,"fresh snapshot not requested");const approval=panel.querySelector('input[type=checkbox]');assert(approval&&!approval.disabled,"approval unavailable");approval.click();assert(panel.textContent.includes("1 review approvals"),"review selection missing");assert(calls===beforeCalls+1,"approval made network call");pre.click();await tick();assert(!panel.querySelector('input[type=checkbox]').checked,"refresh retained approvals");hold=true;pre.click();await tick();assert(typeof delayed==="function","review pending snapshot");tab("Overview").click();delayed(snap);hold=false;await tick();assert(!panel.querySelector('input[type=file]')&&!panel.textContent.includes("Synthetic migration"),"private review restored after navigation");
 assert(selectModule(root,"overview"),"leave module");await tick();assert(!panel.querySelector(".gm-tabs button"),"private data not cleared");
 assert(selectModule(root,"gus-macker"),"reenter");hold=true;load.click();await tick();assert(typeof delayed==="function","delayed request missing");authorized=false;gm.clear();root.hidden=true;delayed(snap);await tick();assert(!panel.querySelector(".gm-tabs button"),"stale response rendered");
 parent.postMessage({name,ok:true},location.origin);
 }catch(err){parent.postMessage({name,ok:false,error:String(err.message)},location.origin);}
}
