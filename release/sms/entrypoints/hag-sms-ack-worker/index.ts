// Locked review package only. No deployment.
import {packagedAckWorker} from "../../practical-ack-worker-candidate.mjs";
import {loadExistingSmsConfig} from "../../existing-config-candidate.mjs";
import postgres from "npm:postgres@3.4.7";
const read=(n:string)=>Deno.env.get(n);
Deno.serve(packagedAckWorker({read,driver:postgres,transport:fetch,loadDb:()=>loadExistingSmsConfig("dispatch",read)}));
