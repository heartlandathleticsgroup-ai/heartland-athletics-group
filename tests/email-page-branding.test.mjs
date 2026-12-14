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
const signup=read("subscribe/email/index.html");assert.match(signup,/id="signup-fields" disabled/);assert.match(signup,/id="sms-channel" disabled hidden/);assert.match(signup,/src="\.\.\/signup\.mjs\?v=continuity-referral1-northamerica1"/);
const prefs=read("preferences/index.html");for(const id of ["status","error","request","redeem","edit","redeem-button","unsubscribe-link","save"])assert.ok(prefs.includes('id="'+id+'"'));
const css=read("assets/css/email-subscription-brand.css");assert.match(css,/grid-template-columns:minmax\(0,1fr\)/);assert.match(css,/var\(--gold\)/);assert.match(css,/\.email-subscriber-layout \[hidden\]\{display:none!important\}/);
console.log("PASS: shared site navigation, responsive branded layout, existing secure form and SMS disabled markers.");

const expectedMenu=[["/contact/","Submit an Interest Form"],["/subscribe/email/","Subscribe to Updates"],["/preferences/","Manage Subscriptions"]];
for(const p of ["index.html","about/index.html","programs/index.html","enforcers/index.html","partners/index.html","gus-macker/index.html","recognition/index.html","contact/index.html","subscribe/email/index.html","preferences/index.html"]){
 const s=read(p),menu=s.match(/<details class="connected-menu">[\s\S]*?<\/details>/)?.[0];
 assert.ok(menu,p);assert.match(menu,/<summary class="nav-cta">Get Connected/);
 assert.deepEqual([...menu.matchAll(/<a href="([^"]+)"(?: aria-current="page")?><svg class="connected-icon" data-icon="([^"]+)"[^>]*aria-hidden="true" focusable="false">[\s\S]*?<\/svg><span>([^<]+)<\/span><\/a>/g)].map(m=>[m[1],m[3]]),expectedMenu,p);
 assert.deepEqual([...menu.matchAll(/data-icon="([^"]+)"/g)].map(m=>m[1]),["clipboard","bell","settings"],p);
 assert.doesNotMatch(menu,/\bopen\b/);assert.match(s,/main\.js\?v=20261126-performance-connected1/);
 assert.match(s,/styles\.css\?v=20261127-mobile-branding-connected2/);
}
// Native inquiry cutover superseded the historical Formspree assertion; verify the real closed-by-default markup.
assert.match(contact,/action="\/contact\/" data-native-cutover="true"/);
assert.match(contact,/<fieldset class="native-inquiry-fields" disabled>/);
assert.match(contact,/id="native-inquiry-challenge" hidden/);
assert.match(contact,/src="\/release\/inquiries\/site-mount\.mjs\?v=6e-public2"/);
assert.doesNotMatch(contact,/action="https:\/\/formspree\.io\//);
assert.match(read("assets/css/styles.css"),/\.connected-menu-panel\{position:static/);
assert.match(read("assets/js/main.js"),/event\.key === "Escape" && connectedMenu\.open/);
console.log("PASS: exact three-option native Get Connected disclosure across ten pages, existing interest form, mobile layout and Escape dismissal.");

assert.match(read("assets/css/styles.css"),/\.connected-icon\{[^}]*color:var\(--gold\)/);
console.log("PASS: decorative gold clipboard, bell and settings SVG icons on every shared menu.");
