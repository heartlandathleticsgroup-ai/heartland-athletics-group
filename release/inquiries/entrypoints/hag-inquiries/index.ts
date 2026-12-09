import postgres from "npm:postgres@3.4.9";
import {createHostedInquiryRuntime} from "../../hosted-runtime-candidate.mjs";
Deno.serve(createHostedInquiryRuntime({kind:"ingress",postgres,read:(name:string)=>Deno.env.get(name),fetcher:globalThis.fetch.bind(globalThis)}));
