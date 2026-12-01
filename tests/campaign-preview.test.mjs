import assert from "node:assert/strict";
import {smsPreview,emailPreview,smsSegments,campaignEstimate,rateMicros,dollars} from "../admin/campaign-preview.mjs";
assert.equal(smsSegments("a".repeat(160)).segments,1);
assert.equal(smsSegments("a".repeat(161)).segments,2);
assert.equal(smsSegments("a".repeat(304)).segments,2);
assert.equal(smsSegments("a".repeat(305)).segments,3);
assert.equal(smsSegments("^".repeat(80)).units,160);
assert.equal(smsSegments("^".repeat(81)).segments,2);
assert.equal(smsSegments("a".repeat(151)+"^"+"a".repeat(151)).segments,3);
assert.equal(smsSegments("😀".repeat(35)).segments,1);
assert.equal(smsSegments("😀".repeat(36)).segments,2);
assert.equal(smsSegments("😀".repeat(66)).segments,2);
assert.equal(smsSegments("😀".repeat(67)).segments,3);
assert.equal(smsSegments("a".repeat(65)+"’".repeat(6)).encoding,"Unicode (UTF-16 units)");
assert.equal(smsSegments("€").units,2);
assert.equal(smsSegments("a".repeat(160)+"\n").segments,2);
const message=smsPreview("Registration is open.");
assert.equal(message,"Heartland Athletics Group: Registration is open. Reply STOP to opt out. HELP for help.");
const e=campaignEstimate({message,recipients:100,baseRate:"0.0083",carrierRate:"0.0045"});
assert.equal(e.totalSegments,100);assert.equal(e.baseMicros,830000);assert.equal(e.totalMicros,1280000);assert.equal(dollars(e.totalMicros),"$1.28");
assert.equal(campaignEstimate({message,recipients:100}).totalMicros,null);
assert.equal(campaignEstimate({message,recipients:0,carrierRate:"0"}).totalMicros,0);
for(const bad of ["-1","1e-3","0.0000001","NaN",""])assert.throws(()=>rateMicros(bad));
assert.throws(()=>campaignEstimate({message,recipients:-1}));
assert.throws(()=>campaignEstimate({message,recipients:1.5}));
assert.throws(()=>smsPreview("  "));
const email=emailPreview("Registration","<script>alert(1)</script>");
assert.equal(email.from,"no-reply@heartlandathleticsgroup.com");
assert.ok(email.body.includes("[Verified business mailing address]"));assert.ok(email.body.includes("[Unsubscribe]"));
assert.equal(email.previewOnly,true);
assert.throws(()=>emailPreview("Injection\nBcc: x","Body"));
console.log("PASS: toll-free segment boundaries, GSM escapes, emoji and Unicode, mandatory preview footer, rate validation, exact cost arithmetic and no external requests");


// Draft administrator controls: injected transport, no hosted RPC or sender.
import {attachSportAdmin,SPORT_ADMIN_RELEASE_ENABLED} from "./fixtures/sport-admin-legacy.mjs";
assert.equal(SPORT_ADMIN_RELEASE_ENABLED,false);
const fields=new Map();
function el(){return {children:[],value:"",checked:false,textContent:"",disabled:false,handlers:{},replaceChildren(...x){this.children=x;},append(...x){this.children.push(...x);},addEventListener(k,fn){const old=this.handlers[k];this.handlers[k]=e=>{old?.(e);return fn(e);};}};}
const field=n=>{if(!fields.has(n))fields.set(n,el());return fields.get(n);};
const panel={querySelector:s=>field(s.slice(12,-1)),ownerDocument:{createElement:()=>el()}};
const root={querySelector:()=>panel};
let allow=true,requests=[],handler,stored=null,loseSave=true,loseApproval=false;
const reviewId="00000000-0000-4000-8000-000000000008";
const api=async args=>{requests.push(args);return handler(args);};
const ui=attachSportAdmin(root,{allowed:()=>allow,api});
const click=async n=>{field(n).handlers.click();await new Promise(r=>setImmediate(r));};
const change=(n,value)=>{field(n).value=value;field(n).handlers.change?.();};
field("channel").value="email";field("update").value="general";field("draft-subject").value="Fixture";field("draft-body").value="No actual message";
handler=async a=>{
 if(a.p_action==="draft-save"){
  stored={ok:true,id:a.p_id,revision:a.p_revision+1,subject:a.p_subject,body:a.p_body,channel:a.p_channel,targets:a.p_targets};
  if(loseSave){loseSave=false;throw Error("Synthetic uncertain save");}return stored;
 }
 if(a.p_action==="draft-read"){assert.equal(a.p_id,stored.id);return stored;}
 if(a.p_action==="draft-list")return [{id:stored.id,revision:stored.revision,subject:stored.subject,channel:stored.channel}];
 if(a.p_action==="campaign-status")return {ok:true,sendAuthorized:false,state:"reviewed",reviewId,revision:stored.revision,frozenCount:2,currentCount:2,matchingCount:2};
 if(a.p_action==="campaign-approve"){if(loseApproval)throw Error("Uncertain");return {ok:true,sendAuthorized:false,state:"approved",reviewId,revision:stored.revision,frozenCount:2,currentCount:2,matchingCount:2};}
 throw Error("Unexpected action");
};
await click("draft-save");assert.match(field("status").textContent,/uncertain/);
const firstId=stored.id;
await click("draft-save");await click("draft-new");assert.equal(requests.filter(x=>x.p_action==="draft-save").length,1);
await click("draft-list");assert.match(field("status").textContent,/reconciled/);assert.equal(stored.id,firstId);
globalThis.confirm=()=>true;
await click("campaign-status");assert.match(field("approval-status").textContent,/Reviewed/);
loseApproval=true;await click("campaign-approve");assert.match(field("approval-status").textContent,/uncertain/);
await click("campaign-approve");assert.equal(requests.filter(x=>x.p_action==="campaign-approve").length,1);
const oldHandler=handler;
handler=async a=>a.p_action==="campaign-status"?{ok:true,sendAuthorized:false,state:"reviewed",reviewId,revision:stored.revision,frozenCount:2,currentCount:1,matchingCount:1}:oldHandler(a);
await click("campaign-status");await click("campaign-approve");assert.equal(requests.filter(x=>x.p_action==="campaign-approve").length,1);assert.match(field("approval-status").textContent,/unchanged audience/);
handler=async a=>a.p_action==="campaign-status"?{ok:true,sendAuthorized:false,state:"reviewed",reviewId,revision:stored.revision+1,frozenCount:2,currentCount:2,matchingCount:2}:oldHandler(a);
await click("campaign-status");assert.doesNotMatch(field("approval-status").textContent,/Reviewed/);
let resolveCount;
handler=a=>a.p_action==="count-union"?new Promise(r=>resolveCount=r):oldHandler(a);
field("count").handlers.click();change("channel","sms");resolveCount({count:99});await new Promise(r=>setImmediate(r));assert.doesNotMatch(field("result").textContent,/99/);
field("count").handlers.click();ui.clear();allow=false;resolveCount({count:100});await new Promise(r=>setImmediate(r));assert.doesNotMatch(field("result").textContent,/100/);assert.equal(field("draft-body").value,"");
console.log("PASS: draft campaign lost-save reconciliation, stale audience and review refusal, no duplicate save, ambiguous approval invalidation and session clear");


// Read-only SMS delivery and pending reply refreshes fail closed instead of showing stale or partial data.
allow=true;ui.clear();
const reply={message_sid:"SM"+"a".repeat(32),reply_text:"Stop",destination:"+12025550123"};
const summary={pending_joins:0,active_sms:0,review_pending:1,unmatched_receipts:0,daily_limit:0,monthly_limit:0,daily_reserved:0,monthly_reserved:0,enrollment_enabled:false,dispatch_enabled:false};
const receipt={last4:"0123",state:"held",delivery_status:"not-reported",review_required:true,created_at:"2026-12-01T00:00:00Z"};
handler=async a=>a.p_action==="sms-review-list"?[reply]:a.p_action==="sms-delivery-summary"?summary:a.p_action==="sms-delivery-list"?[receipt]:oldHandler(a);
await click("review-load");assert.equal(field("review-list").children.length,1);
await click("delivery-load");assert.equal(field("delivery-list").children.length,1);assert.match(field("delivery-summary").textContent,/dispatch: locked/);
handler=async a=>a.p_action==="sms-review-list"?[reply,{...reply,message_sid:"bad"}]:a.p_action==="sms-delivery-summary"?summary:a.p_action==="sms-delivery-list"?[{...receipt,last4:"bad"}]:oldHandler(a);
await click("review-load");assert.equal(field("review-list").children.length,0);assert.match(field("optout-status").textContent,/unavailable/);
await click("delivery-load");assert.equal(field("delivery-list").children.length,0);assert.match(field("delivery-summary").textContent,/unavailable/);
handler=async a=>{throw Error("Synthetic unavailable");};
await click("delivery-load");await click("review-load");assert.match(field("delivery-summary").textContent,/unavailable/);assert.match(field("optout-status").textContent,/unavailable/);
console.log("PASS: failed or malformed SMS status refresh clears stale/partial rows; no provider calls");
