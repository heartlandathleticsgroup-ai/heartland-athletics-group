import {createVolunteerRuntime} from "./hosted-runtime.mjs";
Deno.serve(createVolunteerRuntime({read:(name:string)=>Deno.env.get(name),request:globalThis.fetch.bind(globalThis)}));
