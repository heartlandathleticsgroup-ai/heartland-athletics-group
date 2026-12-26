// Review-only isolated adaptation of PR142 admin/auth.js mount and hide lifecycle.
import {attachOwnerReconsent} from "../bounded-owner-reconsent-candidate.mjs";
export function mountCombinedOwner({host,allowed,client,data,attachRecipientTimezone,Observer,cryptoSource,clock,mode}){
 if(mode!=="isolated")throw Error("Combined release not authorized");
 const ownerAllowed=()=>allowed()&&!host.hidden&&host.isConnected;
 const owner=attachOwnerReconsent(host,{mode:"isolated",allowed:ownerAllowed,cryptoSource,clock,rpc:async(name,args)=>{if(!ownerAllowed()||name!=="hag_sms_owner_reconsent")throw Error("Access unavailable");return data(await client.rpc(name,args));}});
 const timezone=attachRecipientTimezone(host,{allowed:ownerAllowed,save:async args=>{if(!ownerAllowed())throw Error("Access unavailable");return data(await client.rpc("hag_sms_admin_timezone",args));}});
 const clear=()=>{owner.clear();timezone.clear();};
 const observer=new Observer(()=>{if(!ownerAllowed())clear();});observer.observe(host,{attributes:true,attributeFilter:["hidden"]});
 return {clear,dispose:()=>{clear();observer.disconnect();}};
}
