import {createCredentialProbe} from "../../credential-probe-candidate.mjs";
Deno.serve(createCredentialProbe({mode:"hosted-review",read:(name:string)=>Deno.env.get(name),request:globalThis.fetch.bind(globalThis)}));
