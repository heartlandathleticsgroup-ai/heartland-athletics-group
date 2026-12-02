import {answerQuestion,SUGGESTIONS} from "./assistant-engine.mjs";
import {loadAssistantFacts,enrichAnswer} from "./assistant-cms.mjs";
import {createPublicClient,createTurnstileClient,renderPublicPlan} from "./assistant-public-client.mjs?v=5";
export function attachAssistant(doc,{loadFacts=loadAssistantFacts,publicClient=createPublicClient({challenge:createTurnstileClient(doc)})}={}){
 if(doc.getElementById("hag-assistant-launcher"))return;
 const node=(tag,attrs={},text="")=>{const el=doc.createElement(tag);for(const [k,v] of Object.entries(attrs))el.setAttribute(k,v);if(text)el.textContent=text;return el;};
 const button=(text,attrs={})=>node("button",{type:"button",...attrs},text);
 const launcher=button("",{id:"hag-assistant-launcher","aria-label":"Ask H.A.G. — open website chat assistant","aria-haspopup":"dialog","aria-controls":"hag-assistant"});
 const icon=node("span",{class:"hag-launcher-icon","aria-hidden":"true"});
 const svg=doc.createElementNS("http://www.w3.org/2000/svg","svg");svg.setAttribute("viewBox","0 0 32 32");svg.setAttribute("width","32");svg.setAttribute("height","32");svg.setAttribute("fill","none");svg.setAttribute("stroke","currentColor");svg.setAttribute("stroke-width","2.2");svg.setAttribute("stroke-linecap","round");svg.setAttribute("stroke-linejoin","round");
 const bubble=doc.createElementNS(svg.namespaceURI,"path");bubble.setAttribute("d","M7 5h18a4 4 0 0 1 4 4v12a4 4 0 0 1-4 4H14l-7 5v-5a4 4 0 0 1-4-4V9a4 4 0 0 1 4-4Z");svg.append(bubble);
 for(const x of [10,16,22]){const dot=doc.createElementNS(svg.namespaceURI,"circle");dot.setAttribute("cx",x);dot.setAttribute("cy","15");dot.setAttribute("r","1.2");dot.setAttribute("fill","currentColor");dot.setAttribute("stroke","none");svg.append(dot);}
 icon.append(svg);
 const launcherCopy=node("span",{class:"hag-launcher-copy"});
 launcherCopy.append(node("span",{class:"hag-launcher-title"},"Ask H.A.G."),node("span",{class:"hag-launcher-subtitle"},"Have a question?"));
 launcher.append(icon,launcherCopy);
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
 const consentBox=node("div",{class:"hag-assistant-consent"});
 const consent=node("input",{type:"checkbox",id:"hag-assistant-ai-consent"});
 const consentLabel=node("label",{for:"hag-assistant-ai-consent","aria-describedby":"hag-assistant-ai-note"},"Use AI (18+)");
 const consentRow=node("div",{class:"hag-assistant-consent-row"});
 const consentChoice=node("div",{class:"hag-assistant-consent-choice"});
 consentChoice.append(consent,consentLabel);
 const privacyDetails=node("details",{class:"hag-assistant-privacy-details"});
 privacyDetails.append(node("summary",{},"Privacy & AI"));
 const consentDetails=node("p",{},"Your question and conversation stay in this browser. If you opt in, Cloudflare receives a bot verification token and approved topic codes. Cloudflare processes security and device signals, including for improving bot detection. The website guide is available without AI.");
 const privacy=node("a",{href:"/privacy/"},"H.A.G. Privacy Policy");
 const note=node("p",{id:"hag-assistant-ai-note"},"Optional • Sends topic codes and security signals to Cloudflare.");
 privacyDetails.append(consentDetails,privacy);
 consentRow.append(consentChoice,privacyDetails);
 const progress=node("p",{role:"status","aria-live":"polite"});
 const challengeContainer=node("div",{"aria-label":"AI security verification"});
 consentBox.append(consentRow,note,challengeContainer,progress);
 consentBox.hidden=!publicClient.ready;
 if(publicClient.ready)disclosure.textContent="Ask about H.A.G. • Do not enter personal information.";
 dialog.append(header,disclosure,transcript,suggestions,consentBox,form,clear);
 doc.body.append(launcher,dialog);
 let topic=null,turns=0,epoch=0,busy=false,controller=null;
 const reset=()=>{epoch++;controller?.abort();controller=null;consent.checked=false;privacyDetails.open=false;progress.textContent="";busy=false;submit.disabled=false;topic=null;turns=0;transcript.replaceChildren(initial);input.value="";suggestions.hidden=false;};
 const ask=async q=>{
  if(busy||typeof q!=="string"||!q.trim()||q.length>400)return;
  // Never echo sensitive input, transmit it, or retain it outside the open dialog.
  if(turns>=12)reset();
  const ticket=epoch;let result=answerQuestion(q,topic),plan=null;
  if(publicClient.ready&&consent.checked){
   busy=true;submit.disabled=true;progress.textContent="Checking AI availability and security verification…";controller=new AbortController();
   try{plan=await publicClient.plan({question:q,previousTopic:topic,consent:true,container:challengeContainer,signal:controller.signal})}catch{}
   if(ticket!==epoch||!dialog.open)return;
   controller=null;busy=false;submit.disabled=false;if(!consent.checked)plan=null;progress.textContent="";
  }
  if(["macker","events","macker-sponsorship"].includes(result.id)||plan){
   busy=true;submit.disabled=true;let facts=null;try{facts=await loadFacts();}catch{};
   if(ticket!==epoch||!dialog.open)return;
   busy=false;submit.disabled=false;result=(consent.checked&&plan?renderPublicPlan(plan,q,facts):null)||enrichAnswer(result,q,facts);
  }
  const answer=node("article",{class:"hag-assistant-answer"});
  // Avoid echoing arbitrary visitor text, even when the privacy filter misses it.
  answer.append(node("h3",{},result.title),node("p",{},result.answer));
  if(publicClient.ready)answer.append(node("p",{class:"hag-assistant-source"},result.mode==="model-composed"?"AI-assisted • Approved H.A.G. information":"Website guide • Approved H.A.G. information"));
  const links=node("div",{class:"hag-assistant-links"});
  for(const [label,href] of result.links)links.append(node("a",{href},label));
  answer.append(links);
  if(result.source)answer.append(node("a",{href:result.source,class:"hag-assistant-source"},result.live?"Source: current published H.A.G. listing":"Source: H.A.G. website"));
  transcript.append(answer);topic=result.id==="unknown"||result.id==="private"?null:result.id;turns++;
  input.value="";suggestions.hidden=true;transcript.scrollTop=transcript.scrollHeight;
 };
 consent.addEventListener("change",()=>{if(!consent.checked)controller?.abort();});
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
