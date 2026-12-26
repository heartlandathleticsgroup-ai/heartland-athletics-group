import {handler} from "./handler.mjs"; Deno.serve(handler((key:string)=>Deno.env.get(key),fetch));
