import {UPDATES} from "../subscribe/sport-contract.mjs";
import {smsPreview,emailPreview,campaignEstimate,dollars,BASE_RATE} from "./campaign-preview.mjs";
export const SPORT_ADMIN_RELEASE_ENABLED=false;
export function attachSportAdmin(root,{allowed,api}){
 const panel=root.querySelector("[data-sport-admin]");if(!panel)return {clear(){}};
 const $=n=>panel.querySelector("[data-sport-"+n+"]"),doc=panel.ownerDocument;
 let epoch=0,busy=false,rules=[],draftId=null,draftRevision=0,savedSnapshot=null,reviewId=null;
 const say=v=>{$("status").textContent=v;};
 const option=(value,text)=>{const e=doc.createElement("option");e.value=value;e.textContent=text;return e;};
 $("update").replaceChildren(...UPDATES.map(([code,label])=>option(code,label)));
 const buttons=["load","save","count","add-rule","draft-list","draft-new","draft-save","optout","review-load","delivery-load","preview-load","campaign-status","campaign-review","campaign-approve","campaign-revoke","timezone-save"].map($).filter(Boolean);
 function clear(){if($("timezone-panel")){$("timezone-destination").value="";$("timezone-jurisdiction").value="";$("timezone-zone").value="";$("timezone-confirmed").checked=false;$("timezone-status").textContent="Not released.";}savedSnapshot=null;reviewId=null;resetApproval();if($("campaign-preview")){$("base-rate").value=BASE_RATE;$("carrier-rate").value="";resetPreview();}if($("delivery-panel")){$("delivery-summary").textContent="Not released.";$("delivery-list").replaceChildren();}if($("optout-panel")){$("optout-destination").value="";$("review-list").replaceChildren();$("optout-status").textContent="Review-only controls; not released.";}epoch++;busy=false;rules=[];draftId=null;draftRevision=0;$("drafts").replaceChildren();$("draft-subject").value="";$("draft-body").value="";$("rules").replaceChildren();$("list").replaceChildren();$("target").replaceChildren(option("","Organization-wide"));$("code").value="";$("label").value="";$("active").checked=false;$("result").textContent="";say(api?"Load sports after administrator verification.":"Sport controls not released.");for(const b of buttons)b.disabled=!api;}
 function resetApproval(){if(!$("approval-panel"))return;reviewId=null;$("approval-status").textContent="Save or reload a private draft, then review its audience.";}
 function draftFingerprint(){return JSON.stringify({subject:$("draft-subject").value.trim(),body:$("draft-body").value.trim(),channel:$("channel").value,targets:rules.length?rules:[{sport:$("target").value||null,update:$("update").value}]});}
 function resetPreview(){resetApproval();if(!$("campaign-preview"))return;$("preview-status").textContent="No current preview. Refresh after changes.";$("preview-message").textContent="";}
 function previewSnapshot(){return {channel:$("channel").value,subject:$("draft-subject").value,body:$("draft-body").value,targets:rules.length?rules.map(x=>({...x})):[{sport:$("target").value||null,update:$("update").value}],baseRate:$("base-rate").value,carrierRate:$("carrier-rate").value};}
 clear();
 async function run(work){if(!api||!allowed()||busy)return;const ticket=epoch;busy=true;for(const b of buttons)b.disabled=true;try{await work(()=>ticket===epoch&&allowed());}catch{if(ticket===epoch&&allowed())say("Unavailable. Verify your administrator session and try again.");}finally{if(ticket===epoch){busy=false;for(const b of buttons)b.disabled=!api;}}}
 async function load(current){const rows=await api({p_action:"catalog"});if(!current())return;if(!Array.isArray(rows))throw Error("Invalid catalog");$("list").replaceChildren();$("target").replaceChildren(option("","Organization-wide"));for(const v of rows){const button=doc.createElement("button");button.type="button";button.className="secondary";button.textContent=v.label+(v.active?"":" (inactive)");button.addEventListener("click",()=>{if(!allowed())return;$("code").value=v.code;$("label").value=v.label;$("active").checked=v.active;});$("list").append(button);if(v.active)$("target").append(option(v.code,v.label));}say("Sports loaded. Categories are not public program commitments.");}
 $("load").addEventListener("click",()=>void run(load));
 $("save").addEventListener("click",()=>void run(async current=>{await api({p_action:"save",p_code:$("code").value.trim(),p_label:$("label").value.trim(),p_active:$("active").checked});if(current())await load(current);}));
 function renderRules(){resetPreview();const root=$("rules");root.replaceChildren();for(const [i,r] of rules.entries()){const row=doc.createElement("p"),remove=doc.createElement("button");remove.type="button";remove.textContent="Remove";remove.addEventListener("click",()=>{if(!allowed()||busy)return;rules.splice(i,1);renderRules();$("result").textContent="";});row.append((r.sport||"Organization-wide")+" — "+r.update+" ",remove);root.append(row);}}
 $("add-rule").addEventListener("click",()=>{if(!allowed()||!api||busy||rules.length>=30)return;const r={sport:$("target").value||null,update:$("update").value};if(!rules.some(x=>x.sport===r.sport&&x.update===r.update)){rules.push(r);renderRules();$("result").textContent="";}});
 $("count").addEventListener("click",()=>void run(async current=>{const v=await api({p_action:"count-union",p_targets:rules.length?[...rules]:[{sport:$("target").value||null,update:$("update").value}],p_channel:$("channel").value});if(current())$("result").textContent=Number.isSafeInteger(v?.count)?v.count+" eligible contact methods (not sent).":"Count unavailable.";}));
 function loadDraft(v){draftId=v.id;draftRevision=v.revision;$("draft-subject").value=v.subject;$("draft-body").value=v.body;$("channel").value=v.channel;rules=v.targets;renderRules();savedSnapshot=draftFingerprint();$("result").textContent="";}
 async function draftList(current){const rows=await api({p_action:"draft-list"});if(!current())return;if(!Array.isArray(rows))throw Error("Invalid drafts");$("drafts").replaceChildren();for(const v of rows){const b=doc.createElement("button");b.type="button";b.className="secondary";b.textContent=v.subject+" ("+v.channel+")";b.addEventListener("click",()=>void run(async active=>{const d=await api({p_action:"draft-read",p_id:v.id});if(active()&&d?.ok===true)loadDraft(d);}));$("drafts").append(b);}}
 $("draft-list").addEventListener("click",()=>void run(draftList));
 $("draft-new").addEventListener("click",()=>{if(!allowed()||!api||busy)return;draftId=null;draftRevision=0;savedSnapshot=null;resetApproval();$("draft-subject").value="";$("draft-body").value="";rules=[];renderRules();$("result").textContent="";say("New draft. Select audience rules before saving.");});
 $("draft-save").addEventListener("click",()=>void run(async current=>{const id=draftId||crypto.randomUUID(),v=await api({p_action:"draft-save",p_id:id,p_revision:draftRevision,p_subject:$("draft-subject").value,p_body:$("draft-body").value,p_targets:rules.length?[...rules]:[{sport:$("target").value||null,update:$("update").value}],p_channel:$("channel").value});if(!current())return;if(v?.ok!==true){say("Draft changed elsewhere. Reload before saving.");return;}loadDraft(v);say("Private draft saved. No message was sent.");await draftList(current);}));
 if($("campaign-preview")){
  for(const n of ["draft-subject","draft-body","base-rate","carrier-rate","channel","target","update"])for(const event of ["input","change"])$(n).addEventListener(event,resetPreview);
  $("preview-load").addEventListener("click",()=>void run(async current=>{
   resetPreview();
   const snapshot=previewSnapshot();
   const {channel,subject,body,targets,baseRate,carrierRate}=snapshot;
   const message=channel==="sms"?smsPreview(body):emailPreview(subject,body);
   const v=await api({p_action:"count-union",p_targets:targets,p_channel:channel});
   if(!current()||JSON.stringify(snapshot)!==JSON.stringify(previewSnapshot()))return;
   if(!Number.isSafeInteger(v?.count)||v.count<0)throw Error("Audience count unavailable");
   if(channel==="sms"){
    const e=campaignEstimate({message,recipients:v.count,baseRate,carrierRate});
    $("preview-message").textContent=message;
    $("preview-status").textContent=e.recipients+" eligible contact methods; "+e.encoding+"; "+e.segments+" segment(s) per recipient; "+e.totalSegments+" total estimated segments; base estimate "+dollars(e.baseMicros)+(e.carrierIncluded?"; estimate including entered carrier fee "+dollars(e.totalMicros):"; carrier fees not included")+". Snapshot only; no send or budget reservation.";
   }else{
    $("preview-message").textContent="From: "+message.from+"\nSubject: "+message.subject+"\n\n"+message.body;
    $("preview-status").textContent=v.count+" eligible email contact methods. No incremental SMS charges; email provider limits and any costs require separate review. Preview only; no send.";
   }
  }));
 }
 if($("approval-panel")){
  const reviewAction=action=>void run(async current=>{
   if(!draftId||!savedSnapshot||savedSnapshot!==draftFingerprint()){$("approval-status").textContent="Save changed draft before review.";return;}
   if(["approve","revoke"].includes(action)&&!reviewId){$("approval-status").textContent="Refresh or freeze the current review first.";return;}
   if(action==="approve"&&!globalThis.confirm("Approve this reviewed draft and audience for internal review only? No message will be sent."))return;
   const snapshot=savedSnapshot, id=draftId, revision=draftRevision, rid=reviewId;
   const result=await api({p_action:"campaign-"+action,p_draft:id,p_revision:revision,...(["approve","revoke"].includes(action)?{p_review:rid}:{})});
   if(!current()||snapshot!==draftFingerprint()||id!==draftId||revision!==draftRevision)return;
   if(result?.ok!==true||result.sendAuthorized!==false){resetApproval();$("approval-status").textContent="Review unavailable or audience/draft changed. Refresh and review again.";return;}
   if(["revoked","not-reviewed"].includes(result.state)){resetApproval();$("approval-status").textContent=result.state==="revoked"?"Review revoked. No send.":"No current review.";return;}
   if(!["reviewed","approved"].includes(result.state)||!/^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i.test(result.reviewId||"")||!["frozenCount","currentCount","matchingCount"].every(k=>Number.isSafeInteger(result[k])&&result[k]>=0))throw Error("Invalid review");
   reviewId=result.reviewId;
   $("approval-status").textContent=(result.state==="approved"?"Internally approved":"Reviewed")+" — frozen: "+result.frozenCount+"; currently eligible: "+result.currentCount+"; unchanged matching: "+result.matchingCount+". "+(result.frozenCount!==result.currentCount||result.frozenCount!==result.matchingCount?"Audience changed; re-review before future delivery. ":"")+"Sending remains locked.";
  });
  for(const action of ["status","review","approve","revoke"])$("campaign-"+action).addEventListener("click",()=>reviewAction(action));
 }
 if($("delivery-panel")){
  $("delivery-load").addEventListener("click",()=>void run(async current=>{
   const summary=await api({p_action:"sms-delivery-summary"});if(!current())return;
   const rows=await api({p_action:"sms-delivery-list"});if(!current())return;
   const fields=["pending_joins","active_sms","review_pending","unmatched_receipts","daily_limit","monthly_limit","daily_reserved","monthly_reserved"];
   if(!summary||!fields.every(k=>Number.isSafeInteger(summary[k])&&summary[k]>=0)||typeof summary.enrollment_enabled!=="boolean"||typeof summary.dispatch_enabled!=="boolean"||!Array.isArray(rows)||rows.length>50)throw Error("Unavailable");
   const states=new Set(["queued","reserved","accepted","held","cancelled"]),delivery=new Set(["not-reported","accepted","queued","sending","sent","delivered","undelivered","failed","canceled"]);
   if(!rows.every(r=>r&&/^\d{4}$/.test(r.last4)&&states.has(r.state)&&delivery.has(r.delivery_status)&&typeof r.review_required==="boolean"&&typeof r.created_at==="string"&&Number.isFinite(Date.parse(r.created_at))))throw Error("Unavailable");
   $("delivery-summary").textContent="Enrollment: "+(summary.enrollment_enabled?"enabled":"locked")+"; dispatch: "+(summary.dispatch_enabled?"enabled":"locked")+". Active SMS: "+summary.active_sms+"; pending JOIN: "+summary.pending_joins+"; replies to review: "+summary.review_pending+"; unmatched receipts: "+summary.unmatched_receipts+". Reserved segments today: "+summary.daily_reserved+"/"+summary.daily_limit+"; month: "+summary.monthly_reserved+"/"+summary.monthly_limit+".";
   $("delivery-list").replaceChildren();
   for(const r of rows){
    const line=doc.createElement("p");
    line.textContent="Number ending "+r.last4+" — "+r.state+" / "+r.delivery_status+(r.review_required?" — review needed":"")+" — "+new Date(r.created_at).toLocaleString();
    $("delivery-list").append(line);
   }
  }));
 }
 if($("timezone-panel")){
  $("timezone-save").addEventListener("click",()=>void run(async current=>{
   const destination=$("timezone-destination").value.trim(),zone=$("timezone-zone").value,jurisdiction=$("timezone-jurisdiction").value.trim().toUpperCase();
   if(!/^\+1[2-9][0-9]{9}$/.test(destination)||!zone||!/^[A-Z]{2}$/.test(jurisdiction)||!$("timezone-confirmed").checked){$("timezone-status").textContent="Enter a directly confirmed number, jurisdiction and time zone.";return;}
   const r=await api({p_action:"sms-timezone-attest",p_destination:destination,p_zone:zone,p_jurisdiction:jurisdiction,p_confirmed:true});
   if(!current())return;
   if(r?.ok!==true||r.sendAuthorized!==false||typeof r.policyReviewed!=="boolean"){$("timezone-status").textContent="Confirmation unavailable.";return;}
   $("timezone-destination").value="";$("timezone-jurisdiction").value="";$("timezone-zone").value="";$("timezone-confirmed").checked=false;
   $("timezone-status").textContent="Recipient confirmation recorded. "+(r.policyReviewed?"Jurisdiction review exists. ":"Jurisdiction policy not reviewed; sending blocked. ")+"No message sent.";
  }));
 }
 if($("optout-panel")){
  const sayOpt=v=>{$("optout-status").textContent=v;};
  const loadReview=async current=>{
   const rows=await api({p_action:"sms-review-list"});if(!current())return;
   if(!Array.isArray(rows)||rows.length>50)throw Error("Unavailable");
   $("review-list").replaceChildren();
   for(const row of rows){
    if(!/^SM[a-fA-F0-9]{32}$/.test(row?.message_sid||"")||typeof row.reply_text!=="string"||row.reply_text.length>1600||!/^\+1[2-9][0-9]{9}$/.test(row.destination||""))throw Error("Unavailable");
    const box=doc.createElement("div"),from=doc.createElement("p"),body=doc.createElement("p"),done=doc.createElement("button");
    from.textContent=row.destination;body.textContent=row.reply_text;done.type="button";done.textContent="Mark reviewed (keep opted out)";
    done.addEventListener("click",()=>void run(async active=>{const r=await api({p_action:"sms-review-close",p_code:row.message_sid});if(active()&&r?.ok===true)await loadReview(active);}));
    box.append(from,body,done);$("review-list").append(box);
   }
   sayOpt(rows.length+" pending replies (up to 50). Marketing remains withdrawn.");
  };
  $("review-load").addEventListener("click",()=>void run(loadReview));
  $("optout").addEventListener("click",()=>void run(async current=>{
   const channel=$("optout-channel").value,destination=$("optout-destination").value.trim();
   if(!["email","sms"].includes(channel)||!destination||!globalThis.confirm("Record withdrawal of all marketing on this channel?"))return;
   const result=await api({p_action:"optout-"+channel,p_code:destination});
   if(current()){if(result?.ok!==true){sayOpt("Opt-out unavailable. Verify the address or number.");return;}$("optout-destination").value="";sayOpt(result.matched===false?"No existing email subscription matched.":"Opt-out recorded. No message sent.");}
  }));
 }
 return {clear};
}
