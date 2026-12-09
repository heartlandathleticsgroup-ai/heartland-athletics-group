import {INQUIRY_RELEASE_ENABLED,normalizeInquiry} from "./contract.mjs";
// No production wiring until the same-origin route, challenge and rollback pass.
// No auto-fallback after an uncertain native submission: duplicate risk.
export function attachInquiryCandidate(form,{enabled=INQUIRY_RELEASE_ENABLED,challenge,submit,randomId,status}={}){
 if(!enabled||!form||typeof challenge!=="function"||typeof submit!=="function"||typeof randomId!=="function"||typeof status!=="function")return false;
 let busy=false,requestId=null,signature=null,complete=false;
 form.addEventListener("submit",async event=>{
  event.preventDefault();if(busy||complete)return;
  if(!form.checkValidity())return;
  let inquiry;try{
   const data=new FormData(form);const fields=Object.fromEntries(["name","email","phone","interest","message"].map(k=>[k,String(data.get(k)??"")]));
   const key=JSON.stringify(fields);if(signature!==null&&key!==signature){status("An earlier submission may have been received. Contact H.A.G. before changing and resending it.");return;}
   requestId??=randomId();signature=key;
   inquiry=normalizeInquiry({requestId,...fields});
  }catch{status("Please check your contact details and message.");if(!busy){requestId=null;signature=null;}return;}
  busy=true;const button=form.querySelector('button[type="submit"]');if(button)button.disabled=true;
  status("Verifying and sending your inquiry…");
  try{
   const result=await submit({challenge:await challenge(),inquiry:{requestId:inquiry.requestId,name:inquiry.name,email:inquiry.email,phone:inquiry.phone??"",interest:inquiry.interest,message:inquiry.message}});
   if(result?.ok===true&&result.reference===requestId){complete=true;form.reset();status("Your inquiry has been received. Thank you for connecting with H.A.G. Submission reference: "+requestId);}
   else status("Receipt not confirmed. Retry the same details or contact H.A.G. directly.");
  }catch{status("Receipt not confirmed. Retry the same details or contact H.A.G. directly.");}
  finally{busy=false;if(button)button.disabled=complete;}
 });return true;
}
