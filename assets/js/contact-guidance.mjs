export function interestGuidance(value){
 const general="Share the details relevant to your inquiry. Please do not include sensitive personal information.";
 const hints=new Map([
 ["Gus Macker - Quincy business sponsorship","Tell us your business name, contact person, sponsorship interests and preferred way to connect. H.A.G. will follow up about available opportunities."],
 ["Sponsorship or community partnership","Tell us about your organization, the programs or events you want to support, and whether you prefer financial or in-kind support."],
 ["Facility or venue partnership","Describe the facility, location, available space, potential dates and contact person."],
 ["Local athlete or team recognition","Describe the accomplishment, event and date. Confirm accuracy and tell us whether permission to publish has been obtained. Do not include private details about minors; photos and permissions can be requested separately."],
 ["Heartland Enforcers Basketball Club","Tell us the athlete's grade or age group, basketball interests and preferred contact method. Do not include sensitive information about minors."],
 ["Competitions, tournaments, or events","Tell us which sport, event type and age group interest you. This is an inquiry, not registration."],
 ["Multi-sport camps or clinics","Tell us which sport, age group and camp or clinic interests you. This is an inquiry, not registration."],
 ["Volunteer opportunities","Tell us what activities interest you, your availability and any relevant experience."]
 ]);
 return hints.get(value)||general;
}
export function attachContactGuidance(doc){
 const form=doc.getElementById("interest-form"),hint=doc.getElementById("interest-guidance"),select=form?.querySelector('select[name="interest"]');
 if(!form||!hint||!select)return;
 const sync=()=>{hint.textContent=interestGuidance(select.value)};
 select.addEventListener("change",sync);sync();
}
if(typeof document!=="undefined")attachContactGuidance(document);
