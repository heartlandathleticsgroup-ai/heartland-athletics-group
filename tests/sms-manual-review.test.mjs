import assert from "node:assert/strict";import {parseReview,resolutionArgs,attachSmsManualReview,SMS_MANUAL_REVIEW_ENABLED} from "../admin/sms-manual-review.mjs";
const v={ok:true,action:"inspect",reference:"SM"+"1".repeat(32),created:"2026-01-01T12:00:00Z",revision:3,last4:"0123",classification:"Invalid JOIN format (code withheld)",stopRetained:true,withdrawn:true};
assert.equal(SMS_MANUAL_REVIEW_ENABLED,false);assert.equal(parseReview(v),v);assert.throws(()=>resolutionArgs(v,false));assert.equal(resolutionArgs(v,true).p_confirm,true);for(const bad of [{...v,stopRetained:false},{...v,withdrawn:false},{...v,reference:"bad"},{...v,classification:"Do not text me"},{...v,last4:"12345678"}])assert.throws(()=>parseReview(bad));assert.doesNotThrow(()=>attachSmsManualReview({get ownerDocument(){throw Error("locked touched DOM")}},{allowed:()=>false,rpc:()=>{throw Error("locked RPC")}}).clear());console.log("PASS: explicit reviewed confirmation and locked default UI");
import {readFileSync} from "node:fs";
assert.match(readFileSync(new URL("../admin/record-operations.mjs",import.meta.url),"utf8"),/attachSmsManualReview\(root\.querySelector\('\[data-module-panel="suppressions"\]'\),\{enabled:true,allowed:/);
class Node {
 constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.textContent="";this.hidden=false;this.disabled=false;this.checked=false;}
 append(...children){this.children.push(...children);}
 prepend(...children){this.children.unshift(...children);}
 replaceChildren(...children){this.children=children;}
 setAttribute(){}
 addEventListener(name,handler){this.listeners[name]=handler;}
 async event(name){await this.listeners[name]?.();}
}
const doc={createElement:tag=>new Node(tag)},panel=new Node("section");panel.ownerDocument=doc;
let allowed=true,calls=[],defer=null;
const handle=attachSmsManualReview(panel,{enabled:true,allowed:()=>allowed,rpc:async(name,args)=>{
 assert.equal(name,"hag_sms_invalid_join_review");calls.push(args);
 if(args.p_action==="inspect")return defer??v;
 return {ok:true,action:"resolve",stopRetained:true,withdrawn:true};
}});
const section=panel.children[0],load=section.children[2],status=section.children[3],detail=section.children[4],label=section.children[5],apply=section.children[6],check=label.children[0];
assert.equal(apply.hidden,true);
await load.event("click");assert.equal(calls.length,1);assert.equal(apply.disabled,true);assert.match(detail.children[0].textContent,/0123/);
await apply.event("click");assert.equal(calls.length,1);
check.checked=true;await check.event("change");assert.equal(apply.disabled,false);
await apply.event("click");assert.equal(calls.length,2);assert.deepEqual(calls[1],resolutionArgs(v,true));assert.match(status.textContent,/STOP and withdrawn consent retained/);
await load.event("click");check.checked=true;await check.event("change");allowed=false;await apply.event("click");assert.equal(calls.length,3);handle.clear();assert.equal(detail.children.length,0);
allowed=true;let finish;defer=new Promise(r=>{finish=r;});const inflight=load.event("click");handle.clear();finish(v);await inflight;assert.equal(detail.children.length,0);assert.equal(apply.hidden,true);
console.log("PASS: actual review attachment, deliberate confirmation, no unconfirmed or signed-out action, stale response cleared");
