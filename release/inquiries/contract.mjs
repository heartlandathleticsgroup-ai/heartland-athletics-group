// Locked candidate. No network, credentials, or live browser registration.
export const INQUIRY_RELEASE_ENABLED=false;
export const TOPICS=Object.freeze({
  "Heartland Enforcers Basketball Club": "enforcers-inquiry",
  "Athlete or family updates": "athlete-family-inquiry",
  "Multi-sport camps or clinics": "multi-sport-inquiry",
  "Sport-specific training": "sport-training-inquiry",
  "Speed, agility, or performance training": "performance-inquiry",
  "Competitions, tournaments, or events": "events-inquiry",
  "Sponsorship or community partnership": "sponsorship-inquiry",
  "Gus Macker - Quincy business sponsorship": "sponsorship-inquiry",
  "2027 Gus Macker Community Support": "gus-macker-support-inquiry",
  "Facility or venue partnership": "facility-inquiry",
  "Coaching or team connection": "coaching-inquiry",
  "Volunteer opportunities": "volunteer-inquiry",
  "Local athlete or team recognition": "recognition-inquiry",
  "General question": "general-inquiry"
});
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const control=/[\x00-\x1f\x7f]/;
const badMessage=/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/;
export function normalizeInquiry(value){
 if(!value||typeof value!=="object"||Array.isArray(value)||Object.keys(value).sort().join(",")!=="email,interest,message,name,phone,requestId")throw Error("Invalid inquiry");
 if(!uuid(value.requestId)||!Object.hasOwn(TOPICS,value.interest)||["name","email","phone","message"].some(k=>typeof value[k]!=="string"))throw Error("Invalid inquiry");
 if(value.name.length>240||value.email.length>508||value.phone.length>64||value.message.length>8000)throw Error("Invalid inquiry");
 const name=value.name.trim(),email=value.email.trim().toLowerCase(),message=value.message.replace(/\r\n?/g,"\n").trim();
 let phone=value.phone.trim();
 if(phone){if(!/^[+0-9(). -]+$/.test(phone))throw Error("Invalid phone");phone=phone.replace(/[(). -]/g,"");if(/^[2-9][0-9]{9}$/.test(phone))phone="+1"+phone;else if(/^1[2-9][0-9]{9}$/.test(phone))phone="+"+phone;if(!/^\+[1-9][0-9]{7,14}$/.test(phone))throw Error("Invalid phone");}
 if(!name||name.length>120||control.test(name)||email.length>254||control.test(email)||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||!message||message.length>4000||badMessage.test(message))throw Error("Invalid inquiry");
 return Object.freeze({requestId:value.requestId,name,email,phone:phone||null,interest:value.interest,message,topic:TOPICS[value.interest]});
}
export function fixedNotification(id){
 if(!uuid(id))throw Error("Invalid notification identity");
 // Intentionally no user-entered text, address, phone, or message in mail.
 return Object.freeze({from:"no-reply@heartlandathleticsgroup.com",to:"jhawkins@heartlandathleticsgroup.com",subject:"New H.A.G. website inquiry",text:"A new website inquiry is available in the H.A.G. Administration Center.\n\nReference: "+id+"\nhttps://heartlandathleticsgroup.com/admin/#inquiry="+id+"\n"});
}
