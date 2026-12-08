// Locked fixed-HTTPS RPC path; no raw login.
import {packagedFixedRuntime} from "../../fixed-rpc-runtime-candidate.mjs";
Deno.serve(packagedFixedRuntime({lane:"campaign",read:(name:string)=>Deno.env.get(name),request:fetch}));
