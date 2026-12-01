// Internal campaign approvals and schedule intent only; no delivery control.
const UUID=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const count=v=>Number.isSafeInteger(v)&&v>=0;
const countNames=["queued","reserved","started","accepted","cancelled","held","reviewRequired"];
export function parseReview(v,revision){
 if(v?.ok!==true||v.sendAuthorized!==false)throw Error("Review unavailable");
 if(["not-reviewed","revoked"].includes(v.state))return {state:v.state,reviewId:null,revision,canApprove:false};
 if(!["reviewed","approved"].includes(v.state)||!UUID.test(v.reviewId)||v.revision!==revision||![v.frozenCount,v.currentCount,v.matchingCount].every(count)||v.matchingCount>v.frozenCount||v.matchingCount>v.currentCount)throw Error("Invalid review");
 return {state:v.state,reviewId:v.reviewId,revision,frozenCount:v.frozenCount,currentCount:v.currentCount,matchingCount:v.matchingCount,canApprove:v.state==="reviewed"&&v.frozenCount>0&&v.frozenCount===v.currentCount&&v.frozenCount===v.matchingCount,audienceCurrent:v.frozenCount>0&&v.frozenCount===v.currentCount&&v.frozenCount===v.matchingCount};
}
export function parseSchedule(v,review){
 if(v?.ok!==true||v.planningOnly!==true||v.reviewId!==review.reviewId||v.revision!==review.revision||!count(v.planVersion)||!["none","planned","cancelled","stale","past-due"].includes(v.planState)||typeof v.deliveryAuthorized!=="boolean"||typeof v.audienceCurrent!=="boolean"||!v.counts||countNames.some(k=>!count(v.counts[k])))throw Error("Invalid schedule response");
 if(v.planState==="none"?(v.planVersion!==0||v.plannedFor!==null):(v.planVersion<1||typeof v.plannedFor!=="string"||!Number.isFinite(Date.parse(v.plannedFor))))throw Error("Invalid schedule date");
 return {planVersion:v.planVersion,planState:v.planState,plannedFor:v.plannedFor,deliveryAuthorized:v.deliveryAuthorized,audienceCurrent:v.audienceCurrent,counts:Object.fromEntries(countNames.map(k=>[k,v.counts[k]]))};
}
const central=new Intl.DateTimeFormat("en-US",{timeZone:"America/Chicago",year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hourCycle:"h23"});
function localKey(ms){const p=Object.fromEntries(central.formatToParts(new Date(ms)).map(x=>[x.type,x.value]));return p.year+"-"+p.month+"-"+p.day+"T"+p.hour+":"+p.minute;}
export function centralScheduleISO(value,now=Date.now()){
 if(typeof value!=="string"||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(value)||!Number.isFinite(now))throw Error("Choose a Central Time date and time.");
 const local=Date.parse(value+":00Z");if(!Number.isFinite(local))throw Error("Invalid date.");
 const matches=[5,6].map(h=>local+h*3600000).filter(ms=>localKey(ms)===value);
 if(matches.length!==1)throw Error("That Central Time is invalid or ambiguous because of daylight saving time. Choose another time.");
 const ms=matches[0];if(ms<now+300000||ms>now+90*86400000)throw Error("Choose a time from five minutes to 90 days ahead.");
 return new Date(ms).toISOString();
}
export const centralLabel=value=>value===null?"Not planned":new Date(value).toLocaleString("en-US",{timeZone:"America/Chicago",timeZoneName:"short"});
