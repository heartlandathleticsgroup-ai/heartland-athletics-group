export const EVENT="20270000-0000-4000-8000-000000000001";
export const CLOSE="2027-05-31T05:00:00.000Z";
export const AGREEMENT="gm-2027-adult-contact-v1";
export const AGREEMENT_TEXT="I am 18 or older and am registering myself or acting as the responsible adult for a group or minor volunteer. I agree that H.A.G. may use the contact and availability information to organize volunteer assignments and contact me about this event. This is a request, not a confirmed assignment or a marketing subscription.";
export const ROLES=[["registration","Registration & check-in"],["scorekeeping","Scorekeeping"],["court","Court operations"],["setup","Setup & teardown"],["hospitality","Hospitality & hydration"],["information","Information booth"],["cleanup","Event cleanup"],["any","General event support"]];
export const DAYS=[["saturday","Saturday, May 29"],["sunday","Sunday, May 30"],["both","Both days"]];
export const SHIFTS=[["morning","Morning"],["afternoon","Afternoon"],["flexible","Flexible"]];
export const TYPES=[["adult","Adult volunteer (18+)"],["guardian","Parent/guardian submitting for youth volunteer(s)"],["group-lead","Adult group coordinator"]];
export const isOpen=(v,now=Date.now())=>v?.ok===true&&v.open===true&&v.agreementVersion===AGREEMENT&&Number.isFinite(Date.parse(v.closesAt))&&now<Math.min(Date.parse(v.closesAt),Date.parse(CLOSE));
export function normalize(v){
 const fields=["id","name","email","phone","organization","registrant","group_size","role_preference","availability","shift_preference","comments","agree","agreement_version"];
 if(!v||typeof v!=="object"||Object.keys(v).sort().join(",")!==fields.sort().join(",")||v.agree!==true||v.agreement_version!==AGREEMENT||typeof v.id!=="string"||!/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v.id))throw Error("Invalid registration");
 const out={...v};
 for(const [key,min,max] of [["name",2,100],["email",3,254],["phone",7,30],["organization",0,120],["comments",0,500]]){if(typeof v[key]!=="string")throw Error("Invalid contact");out[key]=v[key].trim();if(out[key].length<min||out[key].length>max||/[\u0000-\u001f\u007f]/.test(out[key]))throw Error("Invalid contact");}
 out.email=out.email.toLowerCase();
 if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(out.email)||!/^[+0-9() .-]{7,30}$/.test(out.phone)||v.phone.replace(/[^0-9]/g,"").length<7||!TYPES.some(([k])=>k===v.registrant)||!ROLES.some(([k])=>k===v.role_preference)||!DAYS.some(([k])=>k===v.availability)||!SHIFTS.some(([k])=>k===v.shift_preference)||!Number.isInteger(v.group_size)||v.group_size<1||v.group_size>25||(v.registrant==="adult"&&v.group_size!==1))throw Error("Invalid registration");
 return out;
}
