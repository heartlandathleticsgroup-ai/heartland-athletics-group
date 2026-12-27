// Public-only topic selection. Visitor text and conversation history remain in the browser.
import {KNOWLEDGE} from "./assistant-knowledge.mjs?v=8";
import {answerQuestion} from "./assistant-engine.mjs?v=8";
const records=new Map(KNOWLEDGE.map(x=>[x.id,x]));
const related=Object.freeze({
 enforcers:["enforcers-availability","subscribe"],"enforcers-availability":["enforcers","subscribe"],
 macker:["macker-registration","macker-national","macker-sponsorship","volunteer"],
 "macker-registration":["macker","macker-national"],"macker-national":["macker-registration","macker"],
 "macker-sponsorship":["macker","sponsorship"],sponsorship:["facilities","macker-sponsorship"],facilities:["sponsorship"],
 programs:["events","enforcers","subscribe"],events:["programs","macker","subscribe"],subscribe:["preferences"]
});
const intents={
 "enforcers-availability":/\b(tryouts?|costs?|fees?|ages?|age groups?|rosters?|availability)\b/i,
 enforcers:/\b(join|apply|interest|play|sign up|begin|get started)\b/i,
 subscribe:/\b(updates|subscribe|notifications|newsletter)\b/i,
 macker:/\b(when|where|dates?|location|venue|weekend)\b/i,
 "macker-registration":/\b(register|registration|enter a team|sign up|registration notifications)\b/i,
 "macker-national":/\b(rules?|costs?|fees?|eligibility|divisions?|how much)\b/i,
 "macker-sponsorship":/\b(sponsor|sponsorship)\b/i,
 sponsorship:/\b(sponsor|sponsorship|in.kind|financial support)\b/i,
 facilities:/\b(facility|facilities|venue|gym)\b/i,
 volunteer:/\b(volunteer|volunteering)\b/i,events:/\b(events?|tournaments?|calendar)\b/i,
 programs:/\b(programs?|camps?|clinics?)\b/i,preferences:/\b(preferences|unsubscribe|opt out)\b/i
};
export const OPENINGS=Object.freeze({direct:"",helpful:"Here’s how H.A.G. can help.",next:"Here’s what you can do next."});
export function validTopics(primary,optional){
 return records.has(primary)&&Array.isArray(optional)&&optional.length>=1&&optional.length<=4&&new Set(optional).size===optional.length&&optional.every(id=>typeof id==="string"&&(related[primary]||[]).includes(id));
}
export function selectTopics(question,previousTopic=null){
 const local=answerQuestion(question,previousTopic);
 const optional=(related[local.id]||[]).filter(id=>intents[id]?.test(question)).slice(0,4);
 return validTopics(local.id,optional)?{primary:local.id,optional}:null;
}
export function validPublicPlan(plan,topics){
 return !!topics&&validTopics(topics.primary,topics.optional)&&!!plan&&typeof plan==="object"&&!Array.isArray(plan)&&Object.keys(plan).sort().join(",")==="include,opening"&&Object.hasOwn(OPENINGS,plan.opening)&&Array.isArray(plan.include)&&plan.include.length>=1&&plan.include.length<=2&&new Set(plan.include).size===plan.include.length&&plan.include.every(id=>topics.optional.includes(id));
}
export function approvedSections(topics,plan){
 return validPublicPlan(plan,topics)?[topics.primary,...plan.include].map(id=>records.get(id)):null;
}
