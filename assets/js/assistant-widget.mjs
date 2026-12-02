import {answerQuestion,SUGGESTIONS} from "./assistant-engine.mjs";
import {loadAssistantFacts,enrichAnswer} from "./assistant-cms.mjs";
export function attachAssistant(doc,{loadFacts=loadAssistantFacts}={}){
 if(doc.getElementById("hag-assistant-launcher"))return;
 const node=(tag,attrs={},text="")=>{const el=doc.createElement(tag);for(const [k,v] of Object.entries(attrs))el.setAttribute(k,v);if(text)el.textContent=text;return el;};
 const button=(text,attrs={})=>node("button",{type:"button",...attrs},text);
 const launcher=button("Ask H.A.G.",{id:"hag-assistant-launcher","aria-haspopup":"dialog","aria-controls":"hag-assistant"});
 const dialog=node("dialog",{id:"hag-assistant","aria-labelledby":"hag-assistant-title","aria-describedby":"hag-assistant-disclosure"});
 const header=node("header",{class:"hag-assistant-head"}),brand=node("div");
 brand.append(node("p",{class:"hag-assistant-eyebrow"},"Heartland Athletics Group"),node("h2",{id:"hag-assistant-title"},"Ask H.A.G."));
 const close=button("Close",{"aria-label":"Close assistant"});header.append(brand,close);
 const disclosure=node("p",{id:"hag-assistant-disclosure"},"Website guide • Uses approved public H.A.G. information and current published event listings when available. Questions stay in your browser. No live AI model is connected. Do not enter personal information.");
 const transcript=node("div",{class:"hag-assistant-transcript",role:"log","aria-live":"polite","aria-label":"Assistant conversation",tabindex:"0"});
 const initial=node("p",{},"Hi! I can help you find programs, Gus Macker information, club opportunities, sponsorships and email updates.");
 transcript.append(initial);
 const suggestions=node("div",{class:"hag-assistant-suggestions","aria-label":"Suggested questions"});
 const form=node("form",{class:"hag-assistant-form"});
 const input=node("input",{id:"hag-assistant-question",type:"text",maxlength:"400",autocomplete:"off",placeholder:"Ask a question…"});
 const label=node("label",{for:"hag-assistant-question"},"Your question");
 const submit=node("button",{type:"submit"},"Ask");
 const clear=button("Clear conversation",{class:"hag-assistant-reset"});
 form.append(label,input,submit);
 dialog.append(header,disclosure,transcript,suggestions,form,clear);
 doc.body.append(launcher,dialog);
 let topic=null,turns=0,epoch=0,busy=false;
 const reset=()=>{epoch++;busy=false;submit.disabled=false;topic=null;turns=0;transcript.replaceChildren(initial);input.value="";suggestions.hidden=false;};
 const ask=async q=>{
  if(busy||typeof q!=="string"||!q.trim()||q.length>400)return;
  // Never echo sensitive input, transmit it, or retain it outside the open dialog.
  if(turns>=12)reset();
  const ticket=epoch;let result=answerQuestion(q,topic);
  if(["macker","events","macker-sponsorship"].includes(result.id)){
   busy=true;submit.disabled=true;let facts=null;try{facts=await loadFacts();}catch{};
   if(ticket!==epoch||!dialog.open)return;
   busy=false;submit.disabled=false;result=enrichAnswer(result,q,facts);
  }
  const answer=node("article",{class:"hag-assistant-answer"});
  // Avoid echoing arbitrary visitor text, even when the privacy filter misses it.
  answer.append(node("h3",{},result.title),node("p",{},result.answer));
  const links=node("div",{class:"hag-assistant-links"});
  for(const [label,href] of result.links)links.append(node("a",{href},label));
  answer.append(links);
  if(result.source)answer.append(node("a",{href:result.source,class:"hag-assistant-source"},result.live?"Source: current published H.A.G. listing":"Source: H.A.G. website"));
  transcript.append(answer);topic=result.id==="unknown"||result.id==="private"?null:result.id;turns++;
  input.value="";suggestions.hidden=true;transcript.scrollTop=transcript.scrollHeight;
 };
 for(const q of SUGGESTIONS){const b=button(q);b.addEventListener("click",()=>{ask(q);input.focus();});suggestions.append(b);}
 form.addEventListener("submit",e=>{e.preventDefault();ask(input.value);input.focus();});
 launcher.addEventListener("click",()=>{dialog.showModal();input.focus();});
 const dismiss=()=>{if(dialog.open)dialog.close();reset();launcher.focus();};
 close.addEventListener("click",dismiss);
 dialog.addEventListener("cancel",e=>{e.preventDefault();dismiss();});
 dialog.addEventListener("close",()=>{if(!dialog.open){reset();launcher.focus();}});
 clear.addEventListener("click",()=>{reset();input.focus();});
 return {launcher,dialog};
}
if(typeof document!=="undefined")attachAssistant(document);
