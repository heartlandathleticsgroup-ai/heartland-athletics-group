// Source-level approval is independent of all private environment flags.
// This module is reviewed in a draft only. Never change this without an approved release.
export const COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED=false;
export function communicationsMode(mode){
 return mode==="isolated-acceptance"||(COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED&&mode==="release-candidate");
}
