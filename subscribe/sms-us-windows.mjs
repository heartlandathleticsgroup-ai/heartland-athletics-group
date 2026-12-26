// Representative IANA rules supported by the current database. Never geolocate
// a recipient by their phone prefix, the machine clock, or a browser default.
const regions = [
 ["America/New_York","Eastern","CT DE FL GA KY MA MD ME MI NC NH NJ NY OH PA RI SC TN VA VT WV"],
 ["America/Indiana/Indianapolis","Eastern (Indiana)","IN"],
 ["America/Chicago","Central","AL AR FL IA IL IN KS KY LA MI MN MO MS ND NE OK SD TN TX WI"],
 ["America/Denver","Mountain (observes daylight saving)","AZ CO ID KS MT ND NE NM NV OR SD TX UT WY"],
 ["America/Phoenix","Arizona (no daylight saving)","AZ"],
 ["America/Los_Angeles","Pacific","CA ID NV OR WA"],
 ["America/Anchorage","Alaska","AK"],
 ["America/Adak","Western Aleutians","AK"],
 ["Pacific/Honolulu","Hawaii","HI"]
];
export const windows = Object.freeze(regions.map(([zone,label,states])=>
 Object.freeze({zone,label,states:Object.freeze(states.split(" "))})));
export function zonesFor(state){
 return windows.filter(r=>r.states.includes(state));
}
export function matchesState(state,zone){
 return zonesFor(state).some(r=>r.zone===zone);
}
export function recipientClock(state,zone,at){
 if(!matchesState(state,zone)||!Number.isFinite(at))return null;
 const fmt=new Intl.DateTimeFormat("en-US",{timeZone:zone,hourCycle:"h23",hour:"2-digit",minute:"2-digit",weekday:"short"});
 const p=Object.fromEntries(fmt.formatToParts(at).map(x=>[x.type,x.value]));
 const opens=state==="TX"&&p.weekday==="Sun"?12:9;
 return {local:p.weekday+" "+p.hour+":"+p.minute,insideRequestedHours:Number(p.hour)>=opens&&Number(p.hour)<19};
}
