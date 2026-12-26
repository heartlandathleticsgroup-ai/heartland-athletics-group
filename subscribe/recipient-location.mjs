import {matchesState,windows,zonesFor} from "./sms-us-windows.mjs";
import {normalizeUSPhone} from "./us-phone.mjs";
export function checkLocation(phone,v){
 if(!normalizeUSPhone(phone))throw Error("Enter a supported U.S. mobile number.");
 if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).length!==3||
    !["state","zone","confirmed"].every(k=>Object.hasOwn(v,k))||
    v.confirmed!==true||!matchesState(v.state,v.zone))throw Error("Choose and confirm the state and time zone where you receive texts.");
 return {state:v.state,zone:v.zone,confirmed:true};
}
export function mountLocation(doc){
 const $=id=>doc.getElementById(id),state=$("sms-state"),zone=$("sms-zone"),ack=$("sms-zone-confirmed"),consent=$("sms-consent");
 const option=(value,label)=>{const o=doc.createElement("option");o.value=value;o.textContent=label;return o;};
 const choices=Array.from(new Set(windows.flatMap(w=>w.states))).sort();
 state.replaceChildren(option("","Select your state"),...choices.map(s=>option(s,s)));
 const invalidate=()=>{ack.checked=false;consent.checked=false;};
 function update(){
  invalidate();
  const available=zonesFor(state.value);
  zone.replaceChildren(option("","Select time zone"),...available.map(w=>option(w.zone,w.label)));
  zone.disabled=!available.length;
 }
 const clear=()=>{state.value="";update();};
 state.addEventListener("change",update);zone.addEventListener("change",invalidate);
 ack.addEventListener("change",()=>{consent.checked=false;});
 $("sms-destination").addEventListener("input",invalidate);
 $("sms-enabled").addEventListener("change",clear);
 $("subscriber-form").addEventListener("reset",clear);
 clear();
 return ()=>({state:state.value,zone:zone.value,confirmed:ack.checked});
}
