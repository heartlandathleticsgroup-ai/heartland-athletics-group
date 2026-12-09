// Locked native Auth machine candidate. No custom login or service-role fallback.
import {packagedNativeRuntime} from "../../native-machine-runtime-candidate.mjs";
Deno.serve(packagedNativeRuntime({lane:"receipts",read:(name:string)=>Deno.env.get(name),request:fetch}));
