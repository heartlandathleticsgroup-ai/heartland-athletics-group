// Locked fixed-HTTPS RPC path, no database login or service-role fallback.
import {packagedFixedRuntime} from "./fixed-rpc-runtime-candidate.mjs";
export function startEdge(lane:"inbound"|"receipts"){
 Deno.serve(packagedFixedRuntime({lane,read:(name:string)=>Deno.env.get(name),request:fetch}));
}
