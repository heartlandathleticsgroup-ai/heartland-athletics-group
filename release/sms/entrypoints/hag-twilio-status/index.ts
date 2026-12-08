import {createLockedHostedHandler} from "../../hosted-entrypoint-candidate.mjs";
Deno.serve(createLockedHostedHandler("receipts"));
