import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
const read=p=>readFileSync(p,"utf8");
const contact=read("contact/index.html");
for(const p of ["subscribe/email/index.html","preferences/index.html"]){
 const s=read(p);
 assert.match(s,/<header class="site-header"/);assert.match(s,/<footer class="site-footer"/);assert.match(s,/class="page-hero section-dark"/);
 assert.match(s,/assets\/js\/main\.js\?v=20261126-performance/);
 assert.match(s,/form-action 'none'/);assert.match(s,/connect-src https:\/\/unrqbfngcgvqnytxbtgj\.supabase\.co;/);assert.match(s,/name="referrer" content="no-referrer"/);
 const header=t=>t.match(/<header class="site-header"[\s\S]*?<\/header>/)[0].replace(' aria-current="page"','');
 assert.equal(header(s),header(contact));
 const ids=[...s.matchAll(/\bid="([^"]+)"/g)].map(x=>x[1]);assert.equal(ids.length,new Set(ids).size);
}
const signup=read("subscribe/email/index.html");assert.match(signup,/id="signup-fields" disabled/);assert.match(signup,/id="sms-channel" disabled hidden/);assert.match(signup,/src="\.\.\/signup\.mjs"/);
const prefs=read("preferences/index.html");for(const id of ["status","error","request","redeem","edit","redeem-button","unsubscribe-link","save"])assert.ok(prefs.includes('id="'+id+'"'));
const css=read("assets/css/email-subscription-brand.css");assert.match(css,/grid-template-columns:minmax\(0,1fr\)/);assert.match(css,/var\(--gold\)/);assert.match(css,/\.email-subscriber-layout \[hidden\]\{display:none!important\}/);
console.log("PASS: shared site navigation, responsive branded layout, existing secure form and SMS disabled markers.");
