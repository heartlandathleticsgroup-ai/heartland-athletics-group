// Integer-cents accounting and offline preflight; no storage, RPC or network.
const validId=x=>typeof x==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const cents=x=>Number.isSafeInteger(x)&&x>=0&&x<=1000000000;
export const validDate=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x+"T00:00:00Z"))&&new Date(x+"T00:00:00Z").toISOString().slice(0,10)===x;
export const conditions={fixed:"Fixed date",unknown:"Deadline not documented",upon_receipt:"Upon receipt",after_invoice_documents:"After invoice / documents",after_closeout:"After closeout"};
export function installments(i){
 const schedule=i.schedule??[];
 if(!cents(i.amount_cents)||i.amount_cents===0||!Array.isArray(schedule)||schedule.length>24)throw Error("Invalid schedule");
 if(!schedule.length){if(!validDate(i.due_on))throw Error("Invalid legacy deadline");return [{amount_cents:i.amount_cents,condition:"fixed",due_on:i.due_on}];}
 if(i.due_on!==null||schedule.some(s=>!s||!cents(s.amount_cents)||s.amount_cents===0||!Object.hasOwn(conditions,s.condition)||s.due_on!=null&&!validDate(s.due_on)||s.condition==="fixed"&&!validDate(s.due_on)||s.condition!=="fixed"&&s.due_on!=null&&(typeof s.evidence!=="string"||!s.evidence.trim()||s.evidence.length>200))||schedule.reduce((n,s)=>n+s.amount_cents,0)!==i.amount_cents)throw Error("Invalid schedule");
 return schedule;
}
export function openInstallments(i,received){
 if(!Number.isSafeInteger(received)||received<0||received>i.amount_cents)throw Error("Invalid receipts");
 // Explicit contractual order, not inferred dates or payment earmarks.
 return installments(i).map((s,slot)=>{const applied=Math.min(received,s.amount_cents);received-=applied;return {...s,slot,open:s.amount_cents-applied};});
}
export function dueLabel(s){return s.due_on??conditions[s.condition];}
export function allocation(s){const a=[s.cash_cents,s.in_kind_cents,s.unallocated_cents??0];if(a.some(x=>!cents(x))||a.reduce((n,x)=>n+x,0)>1000000000)throw Error("Invalid allocation");return {cash:a[0],inKind:a[1],unallocated:a[2],total:a.reduce((n,x)=>n+x,0)};}
export function validReceipt(p,today,allowUnknown=false){
 if(!p||!cents(p.amount_cents)||p.amount_cents===0||!validDate(today))return false;
 if(p.received_on===null)return allowUnknown&&p.deposited_on===null&&typeof p.reference==="string"&&p.reference.trim().length>0&&p.reference.length<=150&&typeof p.receipt_evidence==="string"&&p.receipt_evidence.trim().length>0&&p.receipt_evidence.length<=200;
 return validDate(p.received_on)&&p.received_on<=today&&(p.deposited_on===null||validDate(p.deposited_on)&&p.deposited_on>=p.received_on&&p.deposited_on<=today)&&((p.receipt_evidence??"")===""||typeof p.receipt_evidence==="string"&&p.receipt_evidence.length<=200);
}
const normalize=x=>String(x??"").trim().toLowerCase();
const rules={sponsors:{key:r=>normalize(r.name),fields:["name","kind","state","cash_cents","in_kind_cents","unallocated_cents","contact_name","email","phone","billing_address","follow_up","notes"]},invoices:{key:r=>normalize(r.invoice_no),fields:["sponsor_id","invoice_no","amount_cents","due_on","schedule","sent_on"]},payments:{key:r=>normalize(r.reference)?r.invoice_id+"|"+normalize(r.reference):null,fields:["invoice_id","amount_cents","received_on","deposited_on","reference","receipt_evidence"]},budget:{key:r=>normalize(r.category)+"|"+normalize(r.label),fields:["label","category","planned_cents","paid_cents","due_on"]}};
const canon=x=>Array.isArray(x)?x.map(canon):x&&typeof x==="object"?Object.fromEntries(Object.keys(x).sort().map(k=>[k,canon(x[k])])):x;
const fallback=k=>k==="unallocated_cents"?0:k==="schedule"?[]:["receipt_evidence","contact_name","email","phone","billing_address","notes"].includes(k)?"":null;
const equivalent=(a,b,fields)=>fields.every(k=>JSON.stringify(canon(a[k]??fallback(k)))===JSON.stringify(canon(b[k]??fallback(k))));
export function preflight(event,snapshot,candidates){
 if(!validId(event)||snapshot.event!==event||snapshot.ok!==true||!validDate(snapshot.today))throw Error("Fresh event snapshot required");
 const result=[];
 for(const [type,{key,fields}] of Object.entries(rules)){
  const existing=snapshot[type],incoming=candidates[type]??[];
  if(!Array.isArray(existing)||!Array.isArray(incoming)||existing.some(x=>!validId(x.id)||x.event_id!==event)||new Set(existing.map(x=>x.id)).size!==existing.length)throw Error("Invalid snapshot");
  for(const [index,r] of incoming.entries()){
   if(!validId(r.id)||r.event_id!==event||Object.hasOwn(r,"confirm"))throw Error("Invalid candidate or unexpected confirmation");
   const k=key(r), matches=existing.filter(x=>x.id===r.id||k&&key(x)===k||type==="payments"&&x.invoice_id===r.invoice_id&&x.amount_cents===r.amount_cents&&(x.received_on==null||r.received_on==null||x.received_on===r.received_on));
   const duplicate=incoming.some((x,j)=>j!==index&&(x.id===r.id||k&&key(x)===k||type==="payments"&&x.invoice_id===r.invoice_id&&x.amount_cents===r.amount_cents&&(x.received_on==null||r.received_on==null||x.received_on===r.received_on)));
   let reason=null;
   try{if(type==="sponsors"){allocation(r);if(!normalize(r.name)||!["sponsor","grant"].includes(r.kind)||!["pending","confirmed","declined"].includes(r.state))throw Error();}
   if(type==="invoices"){installments(r);if(!normalize(r.invoice_no)||!validId(r.sponsor_id))throw Error();}
   if(type==="payments"&&(!validId(r.invoice_id)||!cents(r.amount_cents)||!r.amount_cents||!validReceipt(r,snapshot.today,true)||!k))throw Error();
   if(type==="budget"&&(!normalize(r.label)||!cents(r.planned_cents)||!cents(r.paid_cents)||r.due_on!=null&&!validDate(r.due_on)))throw Error();
   }catch{reason="incomplete or invalid source record";}
   const identical=matches.length===1&&matches[0].id===r.id&&equivalent(matches[0],r,fields);
   const status=duplicate?"conflict":reason?"blocked":matches.length?(identical?"already-recorded":"conflict"):"review-new";
   result.push({type,id:r.id,status,reason:duplicate?"duplicate within source":reason??(status==="conflict"?"existing ID or natural key differs":null)});
  }
 }
 // Parent dependencies, amounts and cumulative limits: never approve an orphan or overbooking.
 const rows=(type)=>candidates[type]??[];
 const decision=(type,id)=>result.find(x=>x.type===type&&x.id===id);
 const block=(entry,reason)=>{if(entry.status==="review-new"){entry.status="blocked";entry.reason=reason;}};
 const approved=(type,id)=>{const incoming=rows(type).find(x=>x.id===id),d=decision(type,id);if(d&&!["review-new","already-recorded"].includes(d.status))return null;
 return snapshot[type].find(x=>x.id===id)??(d?.status==="review-new"?incoming:null);};
 const pending=(type)=>rows(type).filter(x=>decision(type,x.id)?.status==="review-new");
 for(const r of pending("invoices")){
 const s=approved("sponsors",r.sponsor_id),entry=decision("invoices",r.id);
 if(!s||s.state!=="confirmed")block(entry,"missing or unconfirmed sponsor");
 else if(snapshot.invoices.filter(i=>i.sponsor_id===s.id).reduce((n,i)=>n+i.amount_cents,0)+pending("invoices").filter(i=>i.sponsor_id===s.id).reduce((n,i)=>n+i.amount_cents,0)>s.cash_cents){
  for(const i of pending("invoices").filter(i=>i.sponsor_id===s.id))block(decision("invoices",i.id),"invoice total exceeds confirmed cash");
 }
 }
 for(const r of pending("payments")){
 const i=approved("invoices",r.invoice_id),entry=decision("payments",r.id);
 if(!i)block(entry,"missing or conflicting invoice");
 else if(snapshot.payments.filter(p=>p.invoice_id===i.id).reduce((n,p)=>n+p.amount_cents,0)+pending("payments").filter(p=>p.invoice_id===i.id).reduce((n,p)=>n+p.amount_cents,0)>i.amount_cents){
  for(const p of pending("payments").filter(p=>p.invoice_id===i.id))block(decision("payments",p.id),"receipts exceed invoice");
 }
 }
 // Review classification only: never submit, mint identifiers, or mark rows confirmed.
 return result;
}
