// Owner-confirmed provider identity; non-secret identifiers, no environment/network.
export const TWILIO_HOSTED_CONFIGURATION_UNLOCKED=false;
export const TWILIO_PROFILE=Object.freeze({
 serviceName:"H.A.G. Subscriber Notifications",
 serviceSid:"MG5781f522355a2a1c8771ee3846890e17",
 number:"+18339470815",
 verification:"owner-confirmed-verified",
 advancedOptOut:false,incoming:"receive",callback:null,validitySeconds:3600
});
export const TWILIO_SECRET_NAMES=Object.freeze({accountSid:"HAG_SMS_TWILIO_ACCOUNT_SID",serviceSid:"HAG_SMS_TWILIO_SERVICE_SID",number:"HAG_SMS_TWILIO_NUMBER",authToken:"HAG_SMS_TWILIO_AUTH_TOKEN"});
const invalid=()=>Error("Twilio configuration rejected");
export function validateTwilioProfile(config){
 try{
  if(!config||Object.keys(config).sort().join(",")!=="accountSid,authToken,number,serviceSid"||
   typeof config.accountSid!=="string"||!/^AC[a-fA-F0-9]{32}$/.test(config.accountSid)||
   typeof config.authToken!=="string"||!(/^[a-fA-F0-9]{32}$/).test(config.authToken)||
   config.serviceSid!==TWILIO_PROFILE.serviceSid||config.number!==TWILIO_PROFILE.number)throw invalid();
  return Object.freeze({...config});
 }catch{throw invalid();}
}
export function loadTwilioProfile(read){
 if(typeof read!=="function")throw invalid();
 try{return validateTwilioProfile(Object.fromEntries(Object.entries(TWILIO_SECRET_NAMES).map(([k,n])=>[k,read(n)])));}
 catch{throw invalid();}
}
// No second SMS response on carrier-managed keywords. Proposed text for a
// separately approved provider-owned HELP configuration or a distinct support
// channel; never emitted by the webhook. Confirm actual carrier HELP behavior.
export const BRANDED_HELP="Heartland Athletics Group: Help at info@heartlandathleticsgroup.com. Reply STOP to unsubscribe. Msg & data rates may apply.";
export const PROVIDER_BLOCK_CODES=Object.freeze(["21610","30630"]);
export function isProviderBlock(code){return typeof code==="string"&&PROVIDER_BLOCK_CODES.includes(code);}
