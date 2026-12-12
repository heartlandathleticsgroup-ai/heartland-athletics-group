// Private local review only. No writes, network transport, storage, HTML injection, or import execution.
import {allocation,installments,validDate,validReceipt,preflight} from "./gus-macker-finance.mjs?v=2";
const types=["sponsors","invoices","payments","budget"],max={sponsors:500,invoices:2000,payments:4000,budget:1000};
const id=x=>typeof x==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const plain=x=>x!==null&&typeof x==="object"&&!Array.isArray(x)&&Object.getPrototypeOf(x)===Object.prototype;
const str=(v,n,required=false)=>typeof v==="string"&&v.length<=n&&(!required||v.trim().length>0);
const cents=v=>Number.isSafeInteger(v)&&v>=0&&v<=1000000000;
const keys={sponsors:["id","event_id","name","kind","state","cash_cents","in_kind_cents","unallocated_cents","contact_name","email","phone","billing_address","follow_up","notes","revision"],invoices:["id","event_id","sponsor_id","invoice_no","amount_cents","due_on","schedule","sent_on"],payments:["id","event_id","invoice_id","amount_cents","received_on","deposited_on","reference","receipt_evidence"],budget:["id","event_id","label","category","planned_cents","paid_cents","due_on","revision"]};
const dateOrNull=v=>v==null||validDate(v);
export function parseReviewFile(raw,event){
 if(typeof raw!=="string"||raw.length>1048576||!id(event))throw Error("Invalid or oversized file");
 const p=JSON.parse(raw);if(!plain(p)||!["7","8"].includes(String(p.version))||p.event_id!==event||!plain(p.candidate_records)||!plain(p.proposed_first_batch)||!Array.isArray(p.proposed_first_batch.candidate_ids))throw Error("Unsupported reconciliation package or event");
 const ids=p.proposed_first_batch.candidate_ids;if(ids.length>250||ids.some(x=>!id(x))||new Set(ids).size!==ids.length)throw Error("Invalid proposed IDs");
 const chosen=new Set(ids),all=new Set(),rows={},held=[];
 for(const type of types){
  const list=p.candidate_records[type];if(!Array.isArray(list)||list.length>max[type])throw Error("Invalid record collection");
  rows[type]=[];
  for(const r of list){
   if(!plain(r)||!id(r.id)||r.event_id!==event||all.has(r.id)||Object.keys(r).some(k=>!keys[type].includes(k)))throw Error("Invalid candidate identity or fields");
   all.add(r.id);
   if(!chosen.has(r.id)){held.push({type,id:r.id,label:String(r.name??r.invoice_no??r.label??r.id).slice(0,150)});continue;}
   if(type==="sponsors"){allocation(r);if(!str(r.name,150,true)||!["sponsor","grant"].includes(r.kind)||!["confirmed","pending","declined"].includes(r.state)||r.revision!==0||!dateOrNull(r.follow_up)||Object.entries({contact_name:150,email:254,phone:60,billing_address:500,notes:1000}).some(([k,n])=>r[k]!=null&&!str(r[k],n)))throw Error("Invalid sponsorship");}
   if(type==="invoices"){installments(r);if(!id(r.sponsor_id)||!str(r.invoice_no,100,true)||!dateOrNull(r.sent_on)||r.sent_on!=null||r.schedule?.some(s=>!plain(s)||Object.keys(s).some(k=>!["amount_cents","condition","due_on","evidence"].includes(k))||s.evidence!=null&&!str(s.evidence,200)))throw Error("Invalid invoice or unsupported sent-state");}
   if(type==="payments"){if(!id(r.invoice_id)||!str(r.reference,150,true)||!str(r.receipt_evidence??"",200)||!cents(r.amount_cents)||r.amount_cents===0||!dateOrNull(r.received_on)||!dateOrNull(r.deposited_on))throw Error("Invalid receipt");}
   if(type==="budget"){if(!str(r.label,150,true)||!["licensing","venue","equipment","marketing","insurance","staffing","other"].includes(r.category)||!cents(r.planned_cents)||!cents(r.paid_cents)||!dateOrNull(r.due_on)||r.revision!==0)throw Error("Invalid expense");}
   rows[type].push(r);
  }
 }
 if(ids.some(x=>!all.has(x)))throw Error("Proposed record missing");
 // Ignore all embedded action lists, summaries, approvals and metadata; only proposed record data is reviewed.
 return {rows,held,version:String(p.version)};
}
export function classifyReview(event,snapshot,pkg){
 if(!snapshot||snapshot.finance_schema!==3)throw Error("Enhanced ledger required");
 for(const type of types){const list=snapshot[type];if(!Array.isArray(list)||list.length>max[type]||list.some(r=>!id(r.id)||r.event_id!==event))throw Error("Invalid live ledger");}
 // Client preflight checks all selected candidate rows against the genuine snapshot.
 const decisions=preflight(event,snapshot,pkg.rows);
 for(const type of types){
  const pending=decisions.filter(d=>d.type===type&&d.status==="review-new");
  if(snapshot[type].length+pending.length>max[type])for(const d of pending){d.status="blocked";d.reason="proposed batch exceeds ledger capacity";}
 }
 const blocked=type=>new Set(decisions.filter(d=>d.type===type&&!["review-new","already-recorded"].includes(d.status)).map(d=>d.id));
 const sponsors=blocked("sponsors");
 for(const d of decisions.filter(d=>d.type==="invoices"&&d.status==="review-new"))if(sponsors.has(pkg.rows.invoices.find(r=>r.id===d.id).sponsor_id)){d.status="blocked";d.reason="parent sponsorship blocked";}
 const invoices=blocked("invoices");
 for(const d of decisions.filter(d=>d.type==="payments"&&d.status==="review-new"))if(invoices.has(pkg.rows.payments.find(r=>r.id===d.id).invoice_id)){d.status="blocked";d.reason="parent invoice blocked";}
 return decisions;
}
const sum=(a,k)=>a.reduce((n,x)=>n+x[k],0);
export function selectionPreview(event,snapshot,pkg,approved){
 const decisions=classifyReview(event,snapshot,pkg),selected={};const eligible=new Set(decisions.filter(d=>d.status==="review-new").map(d=>d.id));
 if([...approved].some(x=>!eligible.has(x)))throw Error("Approval includes blocked or existing record");
 for(const type of types)selected[type]=pkg.rows[type].filter(x=>approved.has(x.id));
 const sub=preflight(event,snapshot,selected);
 if(sub.some(x=>x.status!=="review-new"))throw Error("Approve required parent records first or resolve balance conflict");
 const merged=Object.fromEntries(types.map(t=>[t,[...snapshot[t],...selected[t]]]));
 if(types.some(t=>merged[t].length>max[t]))throw Error("Ledger capacity exceeded");
 const confirmed=merged.sponsors.filter(s=>s.state==="confirmed");
 const cash=sum(confirmed,"cash_cents"),invoice=sum(merged.invoices,"amount_cents"),receipt=sum(merged.payments,"amount_cents");
 return {cash,inKind:sum(confirmed,"in_kind_cents"),unallocated:confirmed.reduce((n,s)=>n+allocation(s).unallocated,0),invoice,receipt,outstanding:invoice-receipt,unbilled:cash-invoice,datedDeposits:sum(merged.payments.filter(p=>p.deposited_on),"amount_cents"),planned:sum(merged.budget,"planned_cents"),paid:sum(merged.budget,"paid_cents")};
}
const usd=n=>new Intl.NumberFormat("en-US",{style:"currency",currency:"USD"}).format(n/100);
export function mountMigrationReview(host,{event,allowed,readSnapshot,mountExecution}){
 const doc=host.ownerDocument,el=(tag,value)=>{const x=doc.createElement(tag);if(value!==undefined)x.textContent=String(value);return x;};
 host.classList.add("gm-migration-review");
 const metricLabels={cash:"Confirmed cash commitments",inKind:"In-kind support",unallocated:"Value awaiting allocation",invoice:"Invoice total",receipt:"Payments received",outstanding:"Outstanding invoices",unbilled:"Unbilled cash commitments",datedDeposits:"Recorded deposits with dates",planned:"Planned expenses",paid:"Expenses paid"};
 const typeLabels={sponsors:"Sponsor / grant",invoices:"Invoice",payments:"Payment",budget:"Expense"};
 const decisionLabels={"review-new":"Eligible for review","already-recorded":"Already recorded — skip",conflict:"Conflict — held",blocked:"Blocked"};
 const status=el("p","Choose a private reconciliation JSON file. Nothing is imported.");status.setAttribute("role","status");
 const file=el("input");file.type="file";file.accept=".json,application/json";file.setAttribute("aria-label","Private reconciliation JSON");
 const refresh=el("button","Fresh authenticated preflight");refresh.type="button";refresh.disabled=true;
 const reset=el("button","Clear private review");reset.type="button";
 const fileName=el("p","No local package loaded.");fileName.className="gm-review-filename";
 const actions=el("div");actions.className="gm-actions";actions.append(refresh,reset);
 const area=el("div");host.append(el("h4","Private migration review — no import"),el("p","Files remain in this browser tab. No payment or source file is uploaded. Approvals are temporary review selections, never authorization to save. Held records are excluded."),file,fileName,actions,status,area);
 let pkg=null,snap=null,approved=new Set(),epoch=0,observed=0,expiry=null,execution=null;const permitted=()=>host.isConnected&&allowed();
 const clear=(keepPicker=false)=>{execution?.clear();execution=null;if(expiry!==null)clearTimeout(expiry);expiry=null;epoch++;pkg=null;snap=null;approved.clear();observed=0;if(!keepPicker)file.value="";fileName.textContent="No local package loaded.";refresh.disabled=true;area.replaceChildren();status.textContent="Private review cleared.";};
 const fresh=()=>permitted()&&snap&&Date.now()-observed<300000;
 function draw(){area.replaceChildren();if(!pkg||!fresh())return;
  const decisions=classifyReview(event,snap,pkg);
  area.append(el("p",pkg.held.length+" held records excluded; source assertions still require human review. Snapshot approvals expire after five minutes and reset on refresh."));
  for(const h of pkg.held)area.append(el("p","Held: "+h.type+" · "+h.label));
  const summary=el("div");summary.className="gm-review-summary";area.append(summary,el("h5","Per-record review approvals"),el("p","Select sponsors first, then their invoices and payments. Expenses may be reviewed independently."));
  const update=()=>{execution?.clear();execution=null;summary.replaceChildren();try{const p=selectionPreview(event,snap,pkg,approved);summary.append(el("h5","Projected ledger after selected records (not imported)"),el("p",approved.size+" review approvals; no write authorization."));const metrics=el("div");metrics.className="gm-kpis";for(const [k,v] of Object.entries(p)){const card=el("div");card.className="gm-kpi";card.append(el("span",metricLabels[k]),el("strong",usd(v)));metrics.append(card);}summary.append(metrics);if(mountExecution){const target=el('div');summary.append(target);execution=mountExecution(target,{readSelection:()=>{if(!fresh())throw Error('Review expired');return {snapshot:snap,pkg,approved:new Set(approved)};},allowed:()=>fresh()&&target.isConnected});}}catch{summary.append(el("p","Selection blocked: approve required parent records or resolve conflicts."));}};
  for(const d of decisions){const r=pkg.rows[d.type].find(x=>x.id===d.id),line=el("div"),check=el("input"),l=el("label");line.className="gm-review-record";l.className="gm-review-choice";check.type="checkbox";check.disabled=d.status!=="review-new";check.checked=approved.has(d.id);const description=el("span");description.className="gm-review-description";description.append(el("strong",r.name??r.invoice_no??r.label??r.reference??r.id),el("span",typeLabels[d.type]+" · "+decisionLabels[d.status]+(d.reason?" ("+d.reason+")":"")));l.append(check,description);
   const detail=el("details");detail.append(el("summary","Review record fields"),el("pre",JSON.stringify(r,null,2)));detail.className="gm-review-details";
   check.addEventListener("change",()=>{if(!fresh()){clear();return;}const next=new Set(approved);if(check.checked)next.add(d.id);else next.delete(d.id);try{selectionPreview(event,snap,pkg,next);approved=next;status.textContent="Review selection updated. No records saved.";}catch{check.checked=approved.has(d.id);status.textContent="Selection refused: approve parents first or remove dependents first."; }update();});
   line.append(l,detail);area.append(line);
  }update();
 }
 file.addEventListener("change",async()=>{const f=file.files?.[0];clear(true);if(!f||!permitted()){clear();return;}const n=epoch;try{if(f.size>1048576)throw Error();const next=parseReviewFile(await f.text(),event);if(n!==epoch||!permitted())return;pkg=next;fileName.textContent="Loaded locally: "+f.name+" (Version "+next.version+")";refresh.disabled=false;status.textContent="Local package loaded. Run fresh authenticated preflight.";}catch{if(n===epoch&&permitted()){clear();status.textContent="File rejected. Select a supported private reconciliation file.";} }});
 refresh.addEventListener("click",async()=>{if(!pkg||!permitted())return;execution?.clear();execution=null;const n=++epoch;if(expiry!==null)clearTimeout(expiry);expiry=null;approved.clear();snap=null;area.replaceChildren();refresh.disabled=true;status.textContent="Requesting fresh administrator-protected snapshot…";try{const v=await readSnapshot();if(n!==epoch||!permitted())return;classifyReview(event,v,pkg);snap=v;observed=Date.now();expiry=setTimeout(()=>{clear();if(permitted())status.textContent="Review expired. Select the local file and run a fresh preflight.";},300000);status.textContent="Preflight complete. Review records individually.";draw();}catch{if(n===epoch&&permitted())status.textContent="Preflight refused. Complete fresh verification and retry."; }finally{if(n===epoch&&permitted())refresh.disabled=!pkg;}});
 reset.addEventListener("click",()=>clear());
 return {clear};
}
