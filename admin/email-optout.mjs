// Email-only manual withdrawal. Existing authorization and server-side proof are required.
export function attachEmailOptout(root,{allowed,withdraw}){
 const panel=root.querySelector("[data-email-optout]");if(!panel)return {clear(){}};
 const $=n=>panel.querySelector("[data-email-optout-"+n+"]"),address=$("address"),confirm=$("confirm"),button=$("submit"),status=$("status");
 let epoch=0,busy=false;
 function clear(){epoch++;busy=false;address.value="";confirm.checked=false;status.textContent="";button.disabled=false;}
 address.addEventListener("input",()=>{confirm.checked=false;status.textContent="";});
 button.addEventListener("click",async()=>{
  if(busy||!allowed())return;
  const destination=address.value.trim().toLowerCase();
  if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(destination)||destination.length>254||!confirm.checked){status.textContent="Enter the address and confirm the opt-out request.";return;}
  const current=++epoch;busy=true;address.disabled=confirm.disabled=button.disabled=true;status.textContent="Recording withdrawal…";
  try{
   const result=await withdraw(destination);
   if(current!==epoch||!allowed())return;
   if(result?.ok!==true){status.textContent="Unable to record the request. Review the address and contact the administrator.";return;}
   address.value="";confirm.checked=false;status.textContent=result.matched===false?"No existing email subscription matched.":"Email withdrawal recorded. No message sent.";
  }catch{if(current===epoch&&allowed())status.textContent="Unable to confirm the withdrawal. Review the current suppression record before retrying.";}
  finally{if(current===epoch){busy=false;address.disabled=confirm.disabled=button.disabled=false;}}
 });
 return {clear:()=>{clear();address.disabled=confirm.disabled=false;}};
}
