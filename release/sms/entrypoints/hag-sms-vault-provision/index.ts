// Review only. Future gateway verify_jwt=true and exact temporary grants required.
import {createVaultProvisioning} from "../../vault-provisioning-candidate.mjs";
Deno.serve(createVaultProvisioning({mode:"hosted-review",read:(name:string)=>Deno.env.get(name),request:fetch}));
