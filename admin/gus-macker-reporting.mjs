// Read-only executive report. No external data, messaging, or document access.
import {allocation,openInstallments} from "./gus-macker-finance.mjs?v=2";
import {operationsSummary} from "./gus-macker-operations.mjs?v=1";
import {shiftMetrics} from "./gus-macker-staffing.mjs?v=1";
const sum=(rows,key)=>rows.reduce((n,r)=>n+Number(r[key]),0);
const money=n=>new Intl.NumberFormat("en-US",{style:"currency",currency:"USD"}).format(n/100);
const nonnegativeInteger=n=>Number.isSafeInteger(n)&&n>=0;
const group=(rows,key,fn)=>Object.entries(rows.reduce((a,r)=>{const k=r[key];if(!Object.hasOwn(a,k))a[k]=[];a[k].push(r);return a;},Object.create(null))).sort(([a],[b])=>a.localeCompare(b)).map(([k,rs])=>fn(k,rs));
export function buildExecutive(fin,vol,staff,ops){
 const event=fin.event,today=fin.today;
 for(const v of [vol,staff,ops])if(v?.ok!==true||v.event!==event)throw Error("Invalid event snapshot");
 if(ops.today!==today||staff.startsOn!==ops.startsOn||staff.endsOn!==ops.endsOn)throw Error("Snapshot dates changed");
 for(const [rows,max] of [[vol.rows,1000],[staff.shifts,300],[staff.allocations,4000],[ops.vendors,500],[ops.agreements,1000],[ops.tasks,2000]])if(!Array.isArray(rows)||rows.length>max||rows.some(r=>r.event_id!==event||typeof r.id!=="string")||new Set(rows.map(r=>r.id)).size!==rows.length)throw Error("Invalid records");
 if(vol.rows.some(r=>!nonnegativeInteger(r.group_size)||r.group_size<1||r.group_size>25||!["pending","confirmed","declined","withdrawn"].includes(r.status))||staff.shifts.some(s=>!nonnegativeInteger(s.capacity)||s.capacity<1||s.capacity>250)||staff.allocations.some(a=>!staff.shifts.some(s=>s.id===a.shift_id)||!vol.rows.some(r=>r.id===a.volunteer_id)||!nonnegativeInteger(a.headcount)||!nonnegativeInteger(a.attended)||a.attended>a.headcount||!Number.isFinite(Number(a.person_hours))||Number(a.person_hours)<0||!["assigned","cancelled","completed"].includes(a.state)))throw Error("Invalid staffing");
 const confirmed=fin.sponsors.filter(s=>s.state==="confirmed"),cash=sum(confirmed,"cash_cents"),inKind=sum(confirmed,"in_kind_cents"),invoiced=sum(fin.invoices,"amount_cents"),received=sum(fin.payments,"amount_cents"),deposited=sum(fin.payments.filter(p=>p.deposited_on),"amount_cents"),planned=sum(fin.budget,"planned_cents"),paid=sum(fin.budget,"paid_cents");
 const receivedByInvoice=new Map();for(const p of fin.payments)receivedByInvoice.set(p.invoice_id,(receivedByInvoice.get(p.invoice_id)||0)+p.amount_cents);
 const aging={"Deadline unresolved":0,"Not due":0,"Due today":0,"1–30 days overdue":0,"31–60 days overdue":0,"61+ days overdue":0};let overdueCount=0,unsent=0;
 const asOf=Date.parse(today+"T00:00:00Z");
 for(const i of fin.invoices){const slots=openInstallments(i,receivedByInvoice.get(i.id)||0).filter(x=>x.open>0);if(!slots.length)continue;let overdue=false;
 for(const x of slots){if(!x.due_on){aging["Deadline unresolved"]+=x.open;continue;}const days=(asOf-Date.parse(x.due_on+"T00:00:00Z"))/86400000;if(!Number.isFinite(days))throw Error("Invalid due date");const bucket=days<0?"Not due":days===0?"Due today":days<=30?"1–30 days overdue":days<=60?"31–60 days overdue":"61+ days overdue";aging[bucket]+=x.open;if(days>0)overdue=true;}
 if(overdue)overdueCount++;if(!i.sent_on)unsent++;
 }
 const byCategory=group(fin.budget,"category",(label,rs)=>({label,planned:sum(rs,"planned_cents"),paid:sum(rs,"paid_cents")}));
 const byMonth=group(fin.payments.map(p=>({...p,month:p.received_on===null?"Date unknown":p.received_on.slice(0,7)})),"month",(label,rs)=>({label,received:sum(rs,"amount_cents")}));
 const depositsByMonth=group(fin.payments.filter(p=>p.deposited_on).map(p=>({...p,month:p.deposited_on.slice(0,7)})),"month",(label,rs)=>({label,deposited:sum(rs,"amount_cents")}));
 const shifts=shiftMetrics(staff.shifts,staff.allocations);if(shifts.some(s=>s.open<0))throw Error("Inconsistent staffing snapshot");
 const byRole=group(shifts,"role_code",(label,rs)=>({label,capacity:sum(rs,"capacity"),reserved:sum(rs,"reserved"),open:sum(rs,"open"),attended:sum(rs,"attended"),hours:sum(rs,"hours")}));
 const activeVol=vol.rows.filter(r=>!["declined","withdrawn"].includes(r.status));const o=operationsSummary(ops);
 const taskCount=ops.tasks.filter(t=>t.state!=="cancelled").length,done=ops.tasks.filter(t=>t.state==="complete").length;
 return {today,financial:{cash,inKind,undated:sum(fin.payments.filter(p=>p.received_on===null),"amount_cents"),unallocated:confirmed.reduce((n,s)=>n+allocation(s).unallocated,0),pending:sum(fin.sponsors.filter(s=>s.state==="pending"),"cash_cents"),invoiced,received,deposited,undeposited:received-deposited,outstanding:invoiced-received,unbilled:cash-invoiced,planned,paid,remaining:planned-paid,netDeposited:deposited-paid,forecast:cash-planned,overdueCount,unsent},aging,byCategory,byMonth,depositsByMonth,staffing:{registrations:vol.rows.length,requested:sum(activeVol,"group_size"),confirmed:sum(vol.rows.filter(r=>r.status==="confirmed"),"group_size"),capacity:sum(shifts,"capacity"),reserved:sum(shifts,"reserved"),open:sum(shifts,"open"),attended:sum(shifts,"attended"),hours:sum(shifts,"hours")},byRole,operations:{vendors:o.vendors,unverified:o.agreements,openTasks:o.tasks,blocked:o.blocked,critical:o.critical,overdue:o.overdue,coverageReview:o.coverage.length,taskCount,done},deadlines:o.items};
}
export function executiveRows(r){
 const rows=[["Section","Metric","Value","Units"]];
 for(const [k,n] of Object.entries(r.financial))rows.push(["Finance",k,["overdueCount","unsent"].includes(k)?n:n/100,["overdueCount","unsent"].includes(k)?"count":"USD"]);
 for(const [k,n] of Object.entries(r.aging))rows.push(["Invoice aging",k,n/100,"USD"]);
 for(const x of r.byCategory){rows.push(["Budget: "+x.label,"planned",x.planned/100,"USD"],["Budget: "+x.label,"paid",x.paid/100,"USD"]);}
 for(const x of r.byMonth)rows.push(["Receipts by month",x.label,x.received/100,"USD"]);
 for(const x of r.depositsByMonth)rows.push(["Deposits by month",x.label,x.deposited/100,"USD"]);
 for(const [k,n] of Object.entries(r.staffing))rows.push(["Staffing",k,n,k==="hours"?"person-hours":"count"]);
 for(const x of r.byRole)for(const k of ["capacity","reserved","open","attended","hours"])rows.push(["Staffing: "+x.label,k,x[k],k==="hours"?"person-hours":"positions"]);
 for(const [k,n] of Object.entries(r.operations))rows.push(["Operations",k,n,"count"]);
 return rows;
}
export function mountExecutive(host,{event,allowed,financeRpc,volunteerRpc,staffingRpc,operationsRpc,parseFinance,csv}){
 const doc=host.ownerDocument,e=(tag,text)=>{const n=doc.createElement(tag);if(text!==undefined)n.textContent=String(text);return n;};
 const area=e("div"),status=e("p","Load a fresh executive report across the event ledgers."),load=e("button","Load / refresh executive report");load.type="button";load.className="secondary";status.setAttribute("role","status");host.append(e("h4","Executive report"),load,status,area);
 const valid=()=>area.isConnected&&allowed();let busy=false,report=null;
 const request=async rpc=>{if(!valid()||typeof rpc!=="function")throw Error();const v=await rpc({p_action:"snapshot",p_event:event,p_data:{}});if(!valid())throw Error();return v;};
 async function refresh(){if(!valid()||busy)return;busy=true;load.disabled=true;report=null;area.replaceChildren();status.textContent="Refreshing event ledgers…";try{
 // Sequential reads avoid holding unnecessary simultaneous event locks.
 const fin=parseFinance(await request(financeRpc)),vol=await request(volunteerRpc),staff=await request(staffingRpc),ops=await request(operationsRpc);
 if(!valid())return;report=buildExecutive(fin,vol,staff,ops);render();status.textContent="Report loaded · "+report.today+" Central. Separate current snapshots; refresh after changes.";
 }catch{if(valid()){report=null;area.replaceChildren();status.textContent="Combined report unavailable. Refresh administrator verification and reload all ledgers.";}}finally{busy=false;load.disabled=false;}}
 load.addEventListener("click",()=>void refresh());
 function table(headers,rows){const wrap=e("div");wrap.className="gm-table-wrap";const t=e("table"),head=e("thead"),tr=e("tr");for(const h of headers){const th=e("th",h);th.scope="col";tr.append(th);}head.append(tr);const body=e("tbody");for(const row of rows){const r=e("tr");for(const cell of row)r.append(e("td",cell??"—"));body.append(r);}t.append(head,body);wrap.append(t);area.append(wrap);if(!rows.length)area.append(e("p","No recorded data."));}
 function kpis(items){const box=e("div");box.className="gm-kpis";for(const [l,n] of items){const c=e("div");c.className="gm-kpi";c.append(e("span",l),e("strong",n));box.append(c);}area.append(box);}
 function progress(label,n,total){const row=e("div");row.className="gm-report-progress";const l=e("p",label+" · "+n+" of "+total);const bar=e("progress");bar.max=Math.max(total,1);bar.value=Math.max(0,Math.min(n,total));bar.setAttribute("aria-label",label);row.append(l,bar);area.append(row);}
 function render(){if(!valid()||!report)return;const r=report,f=r.financial,s=r.staffing,o=r.operations;area.replaceChildren();
 area.append(e("h4","Funding and cash position"));
 kpis([["Confirmed cash commitments",money(f.cash)],["Pending cash commitments",money(f.pending)],["Confirmed in-kind value",money(f.inKind)],["Confirmed unallocated value",money(f.unallocated)],["Received",money(f.received)],["Received — date unknown",money(f.undated)],["Deposited",money(f.deposited)],["Received, not deposited",money(f.undeposited)],["Outstanding invoices",money(f.outstanding)],["Unbilled commitments",money(f.unbilled)],["Planned expenses",money(f.planned)],["Expenses paid",money(f.paid)],["Recorded net cash",money(f.netDeposited)],["Commitments less planned expense",money(f.forecast)]]);
 area.append(e("p","No assumed team-entry fees or unrecorded income. In-kind and unallocated support are not cash. Recorded net cash is not a reconciled bank balance. Forecast excludes pending commitments. Expense dates are not a complete payment history."));
 progress("Confirmed cash received",f.received,f.cash);progress("Planned costs paid",f.paid,f.planned);
 area.append(e("h4","Invoice aging"),e("p",f.overdueCount+" overdue invoices · "+f.unsent+" open invoices not marked sent"));table(["Age","Open amount"],Object.entries(r.aging).map(([k,n])=>[k,money(n)]));
 area.append(e("h4","Expense categories"));table(["Category","Planned","Paid","Remaining"],r.byCategory.map(x=>[x.label,money(x.planned),money(x.paid),money(x.planned-x.paid)]));
 area.append(e("h4","Cash receipt and deposit history"));table(["Month","Received","Deposited"],[...new Set([...r.byMonth,...r.depositsByMonth].map(x=>x.label))].sort().map(m=>[m,money(r.byMonth.find(x=>x.label===m)?.received||0),money(r.depositsByMonth.find(x=>x.label===m)?.deposited||0)]));
 area.append(e("h4","Volunteer and staffing coverage"));kpis([["Registrations",s.registrations],["Requested people",s.requested],["Confirmed people",s.confirmed],["Required positions",s.capacity],["Reserved positions",s.reserved],["Unfilled positions",s.open],["Attended positions",s.attended],["Recorded person-hours",s.hours]]);
 progress("Shift staffing coverage",s.reserved,s.capacity);table(["Role","Required","Reserved","Open","Attended","Person-hours"],r.byRole.map(x=>[x.label,x.capacity,x.reserved,x.open,x.attended,x.hours]));area.append(e("p","Positions are counted per shift, not as unique volunteers. Attendance uses the detailed shift ledger only."));
 area.append(e("h4","Event operations and readiness"));kpis([["Active vendors",o.vendors],["Unverified agreements",o.unverified],["Open tasks",o.openTasks],["Blocked tasks",o.blocked],["Critical open tasks",o.critical],["Overdue follow-ups",o.overdue],["Coverage records needing review",o.coverageReview]]);progress("Checklist tasks completed",o.done,o.taskCount);table(["Type","Item","Due","State"],r.deadlines.map(x=>[x.type,x.title,x.due,x.state]));area.append(e("p","Only entered records are evaluated. Empty records or a complete checklist do not certify event readiness."));
 const b=e("button","Download aggregate executive report CSV");b.type="button";b.className="secondary";b.addEventListener("click",()=>{if(!valid()||busy||!report)return;const url=URL.createObjectURL(new Blob(["\ufeff",csv(executiveRows(report))],{type:"text/csv;charset=utf-8"}));const a=e("a");a.href=url;a.download="gus-macker-2027-executive-"+report.today+".csv";a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);});area.append(b,e("p","Aggregate CSV excludes contact details, document contents and W-9 metadata."));
 }
}
