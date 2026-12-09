import {createHostedInquiryRuntime} from "../../hosted-runtime-candidate.mjs";
Deno.serve(createHostedInquiryRuntime({kind:"ingress",read:(name:string)=>Deno.env.get(name),fetcher:globalThis.fetch.bind(globalThis)}));
