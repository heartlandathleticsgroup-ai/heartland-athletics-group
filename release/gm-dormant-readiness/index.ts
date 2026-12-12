import {createDormantReadiness} from "./handler.mjs";
Deno.serve(createDormantReadiness({read:(name:string)=>Deno.env.get(name),request:globalThis.fetch.bind(globalThis)}));
