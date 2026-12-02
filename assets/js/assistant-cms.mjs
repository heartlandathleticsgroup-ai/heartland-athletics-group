import {BASE,KEY,FEATURE_EVENT} from "./cms-render.mjs?v=3";
const dateOK=v=>typeof v==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&!Number.isNaN(Date.parse(v+"T12:00:00Z"))&&new Date(v+"T12:00:00Z").toISOString().slice(0,10)===v;
const safeText=(v,max)=>typeof v==="string"&&v.length>0&&v.length<=max&&!/[<>\u0000-\u001f]/.test(v)?v.trim():null;
const dateLabel=v=>new Intl.DateTimeFormat("en-US",{month:"long",day:"numeric",year:"numeric",timeZone:"UTC"}).format(new Date(v+"T12:00:00Z"));
export function publicFacts(rows){
 if(!Array.isArray(rows)||rows.length>600)throw Error("Unavailable");
 const facts={macker:null,events:[],sponsors:[]};
 for(const row of rows){
  const c=row?.content,title=safeText(c?.title,150);
  if(!title)continue;
  if(row.kind==="event"&&dateOK(c.date)){
   const end=dateOK(c.end_date)&&c.end_date>=c.date?c.end_date:c.date;
   const fact={title,date:c.date,end,location:safeText(c.location,120)||""};
   if(row.id===FEATURE_EVENT){if(facts.macker)throw Error("Ambiguous event");facts.macker=fact;}
   else facts.events.push(fact);
  }
  if(row.kind==="sponsor"&&["gus-macker","gus-macker-featured"].includes(c.scope))facts.sponsors.push(title);
 }
 facts.events.sort((a,b)=>a.date.localeCompare(b.date));facts.sponsors=[...new Set(facts.sponsors)].sort((a,b)=>a.localeCompare(b));return facts;
}
// Only the existing public publication projection is read. No question, user identity or chat history is sent.
export async function loadAssistantFacts(fetcher=globalThis.fetch){
 const res=await fetcher(BASE+"/rest/v1/hag_cms_publications?select=id,kind,content&kind=in.(event,sponsor)&limit=600",{headers:{apikey:KEY},credentials:"omit",cache:"no-store",signal:AbortSignal.timeout(4000)});
 if(!res.ok)throw Error("Unavailable");
 const rows=await res.json();return publicFacts(rows);
}
export function enrichAnswer(result,question,facts,now=new Date()){
 const q=String(question).toLowerCase(),today=now.toISOString().slice(0,10);
 if(result.id==="macker"){
  const f=facts?.macker;
  const answer=f?"The currently published local event listing is "+f.title+" — "+dateLabel(f.date)+(f.end!==f.date?" to "+dateLabel(f.end):"")+(f.location?" • "+f.location:"")+". "+(f.end<today?"This listing is for a past date. ":"")+"Check the dedicated page for the latest confirmed local details.":"I cannot verify the current published Gus Macker event listing. Please check the local event page or contact H.A.G. for the latest confirmed dates and venue.";
  return {...result,answer,live:!!f};
 }
 if(result.id==="events"&&facts){
  const upcoming=[...(facts.macker?[facts.macker]:[]),...facts.events].filter(x=>x.end>=today).sort((a,b)=>a.date.localeCompare(b.date)).slice(0,4);
  return {...result,answer:upcoming.length?"Currently published upcoming events: "+upcoming.map(x=>x.title+" ("+dateLabel(x.date)+(x.end!==x.date?" to "+dateLabel(x.end):"")+")").join("; ")+". Check the Events page for details and availability.":"There are no upcoming dated events in the current public listing. Check the Events page or subscribe for announcements.",live:true};
 }
 if(result.id==="macker-sponsorship"&&/\b(who|which|list|names?)\b/.test(q)&&/sponsors?/.test(q)){
  return {...result,answer:facts?.sponsors.length?"The currently published Gus Macker – Quincy sponsor directory includes "+facts.sponsors.slice(0,20).join(", ")+". Visit the sponsor directory for the current full list.":"I cannot verify a current published sponsor list. Please visit the event sponsor directory.",live:!!facts};
 }
 return result;
}
