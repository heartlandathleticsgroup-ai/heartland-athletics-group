// Phase 5B: performance and aggregate traffic only. Public site token, not an API credential.
export const PUBLIC_ANALYTICS=Object.freeze({enabled:true,token:"353fabff46704ca59061e61c70da7c0d"});
const origins=new Set(["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"]);
const paths=new Set(["/","/about/","/events/","/programs/","/enforcers/","/gus-macker/","/partners/"]);
const beacon="https://static.cloudflareinsights.com/beacon.min.js";
export function eligible(location,referrer="",navigator={},topLevel=true){
 if(!topLevel||navigator.globalPrivacyControl===true||navigator.doNotTrack==="1"||navigator.doNotTrack==="yes"||typeof location!=="string")return false;
 try{
  const u=new URL(location);
  if(!origins.has(u.origin)||!paths.has(u.pathname)||u.search||u.hash||u.username||u.password)return false;
  if(referrer){
   const r=new URL(referrer);
   // Accept origin-only external referrals and exact safe same-site pages. Never send token-bearing,
   // unreviewed paths, query strings, fragments or credentials to the provider.
   if(!["https:","http:"].includes(r.protocol)||r.search||r.hash||r.username||r.password)return false;
   if(origins.has(r.origin)?!paths.has(r.pathname):r.pathname!=="/")return false;
  }
  return true;
 }catch{return false}
}
export function installAnalytics(doc,win,config=PUBLIC_ANALYTICS){
 if(config.enabled!==true||config.token!==PUBLIC_ANALYTICS.token||doc.getElementById("hag-web-analytics"))return false;
 if(!eligible(win.location.href,doc.referrer,win.navigator,win.top===win))return false;
 // Navigation timing may retain the original URL even after history changes.
 const navigation=win.performance?.getEntriesByType?.("navigation")?.[0]?.name;
 if(navigation&&(!eligible(navigation,doc.referrer,win.navigator,true)||new URL(navigation).href!==new URL(win.location.href).href))return false;
 const script=doc.createElement("script");
 script.id="hag-web-analytics";script.type="module";script.async=true;script.referrerPolicy="no-referrer";
 script.src=beacon+"?token="+config.token;
 doc.head.append(script);return true;
}
if(typeof document!=="undefined"&&typeof window!=="undefined")installAnalytics(document,window);
