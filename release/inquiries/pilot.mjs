import {INQUIRY_SITE_KEY} from "./site-config.mjs";
import {loadInquiryWidget} from "./site-mount.mjs";
import {mountInquiryForm} from "./browser-transport-candidate.mjs";
// Separate pilot lock; never enable public site mount to test this page.
export const INQUIRY_PILOT_ENABLED=false;
export async function mountPilot(doc,win,{enabled=INQUIRY_PILOT_ENABLED,siteKey=INQUIRY_SITE_KEY}={}){
 const form=doc.getElementById("pilot-form"),status=doc.getElementById("pilot-status"),container=doc.getElementById("pilot-challenge");
 if(!form||!status||!container)return false;
 const deny=e=>e.preventDefault();form.addEventListener("submit",deny);
 if(!enabled||!siteKey)return false;
 try{
 const ts=await loadInquiryWidget(doc,win);
 const ok=mountInquiryForm(form,{enabled:true,turnstile:ts,siteKey,container,status:t=>{status.textContent=t;},randomId:()=>form.elements.namedItem("pilot").value.trim().toLowerCase()});
 if(!ok)return false;
 form.querySelector("fieldset").disabled=false;form.querySelector('button[type="submit"]').disabled=false;status.textContent="Ready for the approved private test.";return true;
 }catch{return false;}
}
if(typeof document!=="undefined"&&typeof window!=="undefined")void mountPilot(document,window);
