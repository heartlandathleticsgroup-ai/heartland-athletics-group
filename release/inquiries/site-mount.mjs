import {INQUIRY_SITE_ENABLED,INQUIRY_SITE_KEY} from "./site-config.mjs?v=6e-public1";
import {mountInquiryForm} from "./browser-transport-candidate.mjs?v=6e2";
const SCRIPT="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
export function loadInquiryWidget(doc,win){
 if(win.turnstile?.render)return Promise.resolve(win.turnstile);
 return new Promise((resolve,reject)=>{
  const timer=win.setTimeout(()=>reject(Error("Verification unavailable")),10000);
  const settle=()=>{win.clearTimeout(timer);if(win.turnstile?.render)resolve(win.turnstile);else reject(Error("Verification unavailable"));};
  let script=[...doc.querySelectorAll("script[src]")].find(s=>s.src===SCRIPT);
  if(!script){script=doc.createElement("script");script.src=SCRIPT;script.async=true;script.defer=true;script.addEventListener("load",settle,{once:true});script.addEventListener("error",()=>{win.clearTimeout(timer);reject(Error("Verification unavailable"));},{once:true});doc.head.append(script);}
  else{script.addEventListener("load",settle,{once:true});script.addEventListener("error",()=>{win.clearTimeout(timer);reject(Error("Verification unavailable"));},{once:true});if(win.turnstile?.render)settle();}
 });
}
export async function attachInquirySite(doc,win,{enabled=INQUIRY_SITE_ENABLED,siteKey=INQUIRY_SITE_KEY}={}){
 if(!enabled||!siteKey)return false;
 const form=doc.getElementById("interest-form"),container=doc.getElementById("native-inquiry-challenge"),status=doc.getElementById("native-inquiry-status");
 if(!form||!container||!status)return false;
 // Only on cutover: prevent submission while native verification initializes.
 // The cutover artifact separately disables native HTML submission and removes the Formspree action.
 // Reject a mismatched cached page rather than enable two submission routes.
 if(form.getAttribute("action")!=="/contact/"||form.getAttribute("data-native-cutover")!=="true")return false;
 const button=form.querySelector('button[type="submit"]'),fields=form.querySelector('fieldset.native-inquiry-fields');
 if(!button||!fields)return false;
 const block=event=>{event.preventDefault();status.textContent="Preparing secure verification. Please wait."};
 form.addEventListener("submit",block);button.disabled=true;status.hidden=false;
 try{
  const ts=await loadInquiryWidget(doc,win);container.hidden=false;
  const ok=mountInquiryForm(form,{enabled:true,turnstile:ts,siteKey,container,status:t=>{status.textContent=t;}});
  if(!ok)throw Error("Verification unavailable");
  form.removeEventListener("submit",block);fields.disabled=false;button.disabled=false;status.textContent="";return true;
 }catch{
  // No attempt was made; fail closed for JS users and offer direct contact.
  container.hidden=true;status.textContent="Secure verification is unavailable. Please contact H.A.G. at info@heartlandathleticsgroup.com or reload this page.";
  return false;
 }
}
if(typeof document!=="undefined"&&typeof window!=="undefined")void attachInquirySite(document,window);
