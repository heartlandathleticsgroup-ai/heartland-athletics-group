// Read-only, authorized contact-level presentation. No identity merging by name, no local persistence.
const views=["contacts","subscribers","preferences","consent","history"];
const statuses=["active","pending","withdrawn","suppressed","unsubscribed","unverified"];
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(v);
const integer=v=>Number.isSafeInteger(v)&&v>=0;
const string=v=>typeof v==="string";
const strings=v=>Array.isArray(v)&&v.every(string);
export function profileArgs(view,query="",channel=null,status=null,offset=0,id=null){
 if(!views.includes(view)||!string(query)||query.length>150||/[\x00-\x1f\x7f]/.test(query)||![null,"email","sms"].includes(channel)||![null,...statuses].includes(status)||!integer(offset)||offset>100000||offset%50)throw Error("Invalid profile filters");
 if(view==="history"?(!uuid(id)||query.trim()||channel!==null||status!==null):id!==null)throw Error("Invalid identity");
 return {p_view:view,p_query:query.trim(),p_channel:channel,p_status:status,p_offset:offset,p_id:id};
}
export function parseProfiles(view,v){
 if(v?.version!==1||v.view!==view||!Array.isArray(v.rows)||v.rows.length>51)throw Error("Invalid profile response");
 const seen=new Set();
 for(const r of v.rows){
  if(!r||!uuid(r.id))throw Error("Invalid row");
  const key=view==="history"?r.kind+":"+r.id:r.id;
  if(seen.has(key))throw Error("Duplicate identity in page");seen.add(key);
  if(view==="history"){
   if(!["legacy-topic","sport"].includes(r.kind)||!uuid(r.method_id)||!["email","sms"].includes(r.channel)||!string(r.destination)||!string(r.event_kind)||!string(r.recorded_at)||!strings(r.selections)||!string(r.version)||!string(r.wording)||!string(r.source))throw Error("Invalid consent record");
  }else{
   if(!string(r.display_name)||!Array.isArray(r.methods)||new Set(r.methods.map(m=>m.id)).size!==r.methods.length||r.methods.some(m=>!uuid(m.id)||!["email","sms"].includes(m.channel)||!statuses.includes(m.status)||!string(m.destination)||m.sports!==null&&!strings(m.sports)||m.update_types!==null&&!strings(m.update_types)||!Array.isArray(m.legacy_topics)||m.legacy_topics.some(t=>!string(t.topic)||!string(t.status))))throw Error("Invalid contact methods");
  }
 }
 if(view!=="history"&&(!v.counts||["matchingContacts","contacts","activeEmailMethods","activeSmsMethods","activeSubscriberContacts"].some(k=>!integer(v.counts[k]))||v.counts.matchingContacts>v.counts.contacts||v.counts.activeSubscriberContacts>v.counts.contacts))throw Error("Invalid counts");
 return {rows:v.rows.slice(0,50),more:v.rows.length===51,counts:v.counts};
}
export function groupHistory(rows){
 const groups=new Map();
 for(const r of rows){
  // Only group legacy rows with identical method, instant, wording, version, event and source.
  // Same instant does not prove one submission. Sport records and separate ledgers stay distinct.
  const key=JSON.stringify(r.kind==="legacy-topic"?[r.kind,r.method_id,r.channel,r.destination,r.recorded_at,r.event_kind,r.version,r.wording,r.source]:[r.kind,r.id]);
  if(!groups.has(key))groups.set(key,{...r,records:[]});
  groups.get(key).records.push(r);
 }
 return [...groups.values()];
}
const format=v=>v==null?"—":String(v);
const labels={general:"General H.A.G. announcements",enforcers:"Heartland Enforcers", "gus-macker":"Gus Macker – Quincy","tryouts-registration":"Tryouts and registrations","camps-clinics":"Camps and clinics","tournaments-events":"Tournaments and events","recreational-leagues":"Youth recreational leagues",sponsorship:"Sponsorship opportunities",volunteer:"Volunteer opportunities","all-sports":"All current and future sports"};
const pretty=s=>labels[s]??s.replaceAll("-"," ").replace(/^./,c=>c.toUpperCase());
export function attachSubscriberProfiles(root,{allowed,rpc}){
 const doc=root.ownerDocument,sections=[];
 const node=(tag,text)=>{const n=doc.createElement(tag);if(text!==undefined)n.textContent=text;return n;};
 const button=t=>{const b=node("button",t);b.type="button";b.className="secondary";return b;};
 const select=(name,values)=>{const l=node("label",name+" "),s=node("select");for(const [v,t] of values){const o=node("option",t);o.value=v;s.append(o);}l.append(s);return [l,s];};
 const detail=(title,content)=>{const d=node("details");d.append(node("summary",title),content);return d;};
 const live=(s,epoch)=>allowed()&&!root.hidden&&!s.panel.hidden&&s.epoch===epoch;
 const call=args=>{if(!allowed())throw Error("Access unavailable");return rpc("hag_admin_subscriber_profiles",args);};
 const clear=(s,filters=true)=>{s.epoch++;s.out.replaceChildren();s.status.textContent="Load consolidated profiles after fresh administrator verification.";s.prev.hidden=s.next.hidden=true;s.offset=0;s.load.disabled=false;if(filters){s.q.value="";s.ch.value="";s.filter.value="";}};
 function history(card,s,id){
  const out=node("div"),status=node("p","Load recorded history."),load=button("Load consent history"),next=button("Next history page"),prev=button("Previous history page");next.hidden=prev.hidden=true;let offset=0,serial=0;
  status.setAttribute("role","status");
  const d=node("details");d.append(node("summary","Consent history — expandable"),load,status,out,prev,next);card.append(d);
  async function run(n){
   const epoch=s.epoch,stamp=++serial;if(!live(s,epoch)||!d.open)return;
   load.disabled=true;prev.hidden=next.hidden=true;out.replaceChildren();status.textContent="Loading secure consent records…";
   try{
    const p=parseProfiles("history",await call(profileArgs("history","",null,null,n,id)));
    if(stamp!==serial||!live(s,epoch)||!d.open)return;
    for(const g of groupHistory(p.rows)){
     const body=node("div");body.append(node("p",g.channel.toUpperCase()+" · "+g.destination),node("p","Ledger: "+g.kind+" · Version: "+g.version+" · Source: "+g.source),node("p",g.wording));
     for(const r of g.records){body.append(node("p",r.selections.map(pretty).join(", ")+" · Record ID: "+r.id));}
     out.append(detail(g.recorded_at+" · "+g.event_kind+" · "+g.records.length+" record(s)",body));
    }
    offset=n;status.textContent=p.rows.length?"Raw records "+(n+1)+"–"+(n+p.rows.length)+". Matching legacy rows grouped for display on this page only.":"No consent records on this page.";
    prev.hidden=n===0;next.hidden=!p.more||n>=100000;
   }catch{if(stamp===serial&&live(s,epoch)&&d.open)status.textContent="History unavailable. Sign in again if needed.";}
   finally{if(stamp===serial)load.disabled=false;}
  }
  load.addEventListener("click",()=>void run(0));prev.addEventListener("click",()=>void run(Math.max(0,offset-50)));next.addEventListener("click",()=>void run(offset+50));
  d.addEventListener("toggle",()=>{if(!d.open){serial++;out.replaceChildren();status.textContent="Load recorded history.";load.disabled=false;prev.hidden=next.hidden=true;}});
 }
 function render(r,s){
  const card=node("article");card.className="plan-block";card.append(node("h4",r.display_name||"Unnamed contact"),node("p","Contact created: "+format(r.created_at)));
  if(!r.methods.length)card.append(node("p","No contact method recorded."));
  for(const m of r.methods){
   const section=node("section");section.className="record-card";
   section.append(node("h5",m.channel.toUpperCase()+" — "+pretty(m.status)),node("p",m.destination),node("p",m.channel==="sms"?"Mobile verified: "+(m.verified_at?"Yes":"No"):"Email contact method"));
   if(m.sports!==null)section.append(node("p","Sports: "+(m.sports.map(pretty).join(", ")||"None selected")));
   if(m.update_types!==null)section.append(node("p","Updates: "+(m.update_types.map(pretty).join(", ")||"None selected")));
   if(m.legacy_topics.length){const list=node("ul");for(const t of m.legacy_topics)list.append(node("li",pretty(t.topic)+" — "+pretty(t.status)));section.append(detail("Original topic subscriptions ("+m.legacy_topics.length+")",list));}
   card.append(section);
  }
  history(card,s,r.id);return card;
 }
 async function load(s,offset=0){
  if(!allowed()||root.hidden||s.panel.hidden)return;
  clear(s,false);const epoch=s.epoch;s.load.disabled=true;s.status.textContent="Loading consolidated profiles…";
  try{
   const p=parseProfiles(s.view,await call(profileArgs(s.view,s.q.value,s.ch.value||null,s.filter.value||null,offset)));
   if(!live(s,epoch))return;
   const c=p.counts;s.out.append(node("p",c.contacts+" unique contacts · "+c.activeSubscriberContacts+" contacts with active preference status · "+c.activeEmailMethods+" active email methods · "+c.activeSmsMethods+" active SMS methods. Counts are not delivery authorization."));
   for(const r of p.rows)s.out.append(render(r,s));
   s.offset=offset;s.status.textContent=p.rows.length?"Showing contacts "+(offset+1)+"–"+(offset+p.rows.length)+" of "+c.matchingContacts:"No matching contacts.";
   s.prev.hidden=offset===0;s.next.hidden=!p.more||offset>=100000;
  }catch{if(live(s,epoch))s.status.textContent="Consolidated profiles unavailable. Use original records below or sign in again.";}
  finally{if(live(s,epoch))s.load.disabled=false;}
 }
 for(const view of views.slice(0,4)){
  const panel=root.querySelector('[data-module-panel="'+view+'"]');if(!panel)continue;
  const section=node("section");section.className="plan-block";section.append(node("h4","Consolidated subscriber profiles"),node("p","One card per stored contact ID. Channel status, current sports and updates, and original consent records. A contact is not necessarily a subscriber."));
  const q=node("input");q.type="search";q.maxLength=150;q.autocomplete="off";q.placeholder="Name, address, sport or topic";const ql=node("label","Search ");ql.append(q);
  const [cl,ch]=select("Channel",[["","All channels"],["email","Email"],["sms","SMS"]]);const [fl,filter]=select("Status",[["","All statuses"],...statuses.map(v=>[v,pretty(v)])]);
  const s={view,panel,q,ch,filter,load:button("Load / search profiles"),status:node("p"),out:node("div"),prev:button("Previous contacts"),next:button("Next contacts"),epoch:0,offset:0};s.status.setAttribute("role","status");section.append(ql,cl,fl,s.load,s.status,s.out,s.prev,s.next);
  // Keep original functionality available without leading with duplicate topic cards.
  const anchor=panel.querySelector("[data-load]");if(anchor){const old=node("div");for(const el of Array.from(panel.children).slice(Array.from(panel.children).indexOf(anchor)))old.append(el);panel.append(section,detail("Original record and audit tools",old));}else panel.append(section);
  sections.push(s);clear(s);
  for(const input of [q,ch,filter])input.addEventListener("input",()=>clear(s,false));
  s.load.addEventListener("click",()=>void load(s));s.prev.addEventListener("click",()=>void load(s,Math.max(0,s.offset-50)));s.next.addEventListener("click",()=>void load(s,s.offset+50));
 }
 const clearAll=()=>{for(const s of sections){clear(s);const d=s.panel.querySelector("details:last-child");if(d)d.open=false;}};
 for(const b of root.querySelectorAll("[data-module]"))b.addEventListener("click",()=>{clearAll();const s=sections.find(x=>x.view===b.dataset.module);if(s&&!s.panel.hidden)void load(s);});
 return {clear:clearAll};
}
