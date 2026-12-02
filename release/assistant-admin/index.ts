import {createRelay} from "./relay-core.mjs";
// Deliberately disabled. Enable only in separately reviewed deployment after secret provisioning.
const RELEASE_ENABLED=false;
Deno.serve(createRelay({enabled:RELEASE_ENABLED,freePlanVerified:false}));
