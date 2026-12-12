import {mountReadiness} from "../admin/gm-readiness.mjs";
import {mountDocuments} from "../admin/gus-macker-documents.mjs";

// Only in the offline fixture. No provider clients, browser storage or network.
export async function acceptance(host,assert,tick){
 const confirm=window.confirm,prompt=window.prompt,click=HTMLAnchorElement.prototype.click;
 let downloaded;
 HTMLAnchorElement.prototype.click=function(){downloaded={name:this.download,url:this.href};};
 try{
  window.confirm=()=>true;
  window.prompt=()=>"Synthetic review";
  host.replaceChildren();
  let resolve,count=0;
  const diagnostic=mountReadiness(host,()=>true,()=>{
   count++;
   return new Promise(done=>{resolve=done;});
  });
  const run=host.querySelector("button");
  run.click();run.click();
  assert(count===1,"Duplicate provider request");
  diagnostic.clear();
  resolve({ok:true});
  await tick();
  assert(host.querySelector("pre").textContent==="","Expired diagnostic response");
  host.replaceChildren();

  await registration(host,assert,tick);
  const event="20270000-0000-4000-8000-000000000001",bucket="hag-gm-documents-private";
  let record,stored,location;
  const actions=[];
  const rpc=async({p_action:a,p_data:d})=>{
   if(a==="snapshot")return {ok:true,event,links:{},rows:record?[record]:[],generalEnabled:true,taxEnabled:false};
   actions.push(a);
   assert(d.confirm===true,"Missing confirmation");
   if(a==="reserve"){
    record={...d,revision:1,state:"pending",created_at:"2026-12-12"};
    location={ok:true,id:d.id,bucket,path:event+"/"+d.id+".pdf",revision:1};
    return location;
   }
   assert(d.revision===record.revision&&d.id===record.id,"Stale file operation");
   if(a==="download")return {...location,revision:d.revision};
   if(a==="finalize")assert(await stored.text()==="%PDF-synthetic","Upload bytes");
   else assert(["archive","restore"].includes(a)&&d.reason==="Synthetic review","Unexpected document action");
   record={...record,revision:record.revision+1,state:a==="archive"?"archived":"ready"};
   return {ok:true,state:record.state};
  };
  mountDocuments(host,{event,allowed:()=>true,rpc,download:async(b,p)=>{
   assert(b===bucket&&p===location.path,"Download path");
   return stored;
  },upload:async(b,p,file)=>{
   assert(!stored&&b===bucket&&p===location.path,"Wrong location or overwrite");
   stored=file;
  }});
  host.querySelector("button").click();await tick();
  assert(host.querySelectorAll("form").length===1,"Tax form exposed");
  const form=host.querySelector("form"),transfer=new DataTransfer();
  transfer.items.add(new File(["%PDF-synthetic"],"synthetic.pdf",{type:"application/pdf"}));
  form.querySelector('[type=file]').files=transfer.files;
  form.querySelector('[type=text]').value="Synthetic PDF";
  form.requestSubmit();
  // The file API and browser IPC are asynchronous. Wait for observable completion,
  // not a fixed 20ms delay or a virtual-time deadline racing file reads.
  async function until(predicate,message){
   const deadline=performance.now()+10000;
   while(!predicate()){
    assert(!host.textContent.includes("Operation not confirmed."),"Document operation refused: "+message);
    assert(performance.now()<deadline,message);
    await tick();
   }
  }
  const idle=()=>!host.querySelector("button").disabled&&host.textContent.includes("Private library records loaded.");
  const findButton=label=>[...host.querySelectorAll("button")].find(x=>x.textContent===label&&!x.disabled);
  for(const [label,expectedAction,expectedState] of [["Download private PDF","download","ready"],["Archive document","archive","archived"],["Restore archived document","restore","ready"]]){
   await until(()=>idle()&&findButton(label),"Missing enabled "+label);
   const previous=actions.length;
   findButton(label).click();
   await until(()=>actions.length===previous+1&&actions.at(-1)===expectedAction&&record.state===expectedState&&idle()&&(expectedAction!=="download"||downloaded!==undefined),"Incomplete "+label);
   if(label==="Download private PDF"){
    assert(downloaded?.name==="gus-macker-"+record.id+".pdf"&&downloaded.url.startsWith("blob:"),"Private download");
   }
  }
  assert(actions.join()==="reserve,finalize,download,archive,restore"&&record.state==="ready","Document history");
 }finally{HTMLAnchorElement.prototype.click=click;window.confirm=confirm;window.prompt=prompt;host.replaceChildren();}
}

import {attachVolunteerSite} from "../release/volunteers/site.mjs";
import {AGREEMENT,CLOSE} from "../release/volunteers/contract.mjs";

async function registration(host,assert,tick){
 host.innerHTML='<a hidden data-gm-volunteer-link></a><section hidden data-gm-volunteer-registration><div data-gm-volunteer-form></div><p data-gm-volunteer-status></p></section>';
 const original=Date.now;
 let callback,posts=0,challengeCount=0;
 const win={crypto,clearTimeout:window.clearTimeout.bind(window),setTimeout:window.setTimeout.bind(window),turnstile:{
  render(_,options){callback=options.callback;return 1;},
  reset(){},execute(){challengeCount++;callback("synthetic");}
 }};
 const request=async(_,options)=>{
  if(options.method==="GET")return Response.json({ok:true,open:true,closesAt:CLOSE,agreementVersion:AGREEMENT});
  const {registration:r}=JSON.parse(options.body);
  assert(r.agree&&r.email==="adult@example.invalid"&&r.group_size===1,"Invalid registration");
  posts++;
  return Response.json({ok:true,accepted:true},{status:202});
 };
 try{
  Date.now=()=>Date.parse("2027-05-01T12:00:00Z");
  assert(!await attachVolunteerSite(document,win,{request}),"Public enrollment open");
  assert(await attachVolunteerSite(document,win,{enabled:true,key:"fixture",request}),"Synthetic enrollment");
  const form=host.querySelector("form");
  for(const [key,value] of Object.entries({name:"Adult Fixture",email:"Adult@example.invalid",phone:"555 010 1234"}))form.elements.namedItem(key).value=value;
  form.requestSubmit();
  await tick();
  assert(!challengeCount&&!posts,"Missing consent accepted");
  form.querySelector("[type=checkbox]").checked=true;
  form.requestSubmit();form.requestSubmit();
  await tick();
  assert(posts===1&&challengeCount===1&&!host.querySelector("form")&&host.textContent.includes("received for review"),"Registration submission");
 }finally{Date.now=original;host.replaceChildren();}
}
