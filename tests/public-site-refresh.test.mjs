import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
const read=p=>readFileSync(p,"utf8");
const home=read("index.html"),event=read("gus-macker/index.html"),css=read("assets/css/public-refresh.css"),contact=read("contact/index.html");
const main=home.slice(home.indexOf("<main"),home.indexOf("</main>"));
assert.ok(main.length<6000,"Homepage main should remain compact");
const events=read("events/index.html");
for(const p of [home,event,events]){
 assert.match(p,/public-refresh\.css\?v=3/);
 assert.match(p,/href="#main-content"/);
 assert.match(p,/data-cms-feature-event/);
 for(const path of ["/subscribe/email/","/preferences/","/contact/","/programs/","/enforcers/","/partners/","/recognition/","/gus-macker/","/events/"])assert.ok(p.includes('href="'+path+'"'),path);
 assert.match(p,/rel="canonical"/);
}
for(const k of ["news","event","sponsor"])assert.ok(home.includes('data-public-cms="'+k+'"'));
assert.equal((main.match(/class="front-tile"/g)||[]).length,4);
assert.match(event,/id="registration-interest"/);
assert.match(event,/Notify Me When Registration Opens/);
assert.match(event,/does not register your team, reserve a spot or guarantee tournament participation/);
assert.match(event,/Brought to you by Heartland Athletics Group/);
assert.match(event,/May 29–30, 2027/);
assert.match(event,/Basketball and Gus Macker - Quincy will be selected/);
assert.equal((event.match(/https:\/\/buy\.stripe\.com\//g)||[]).length,5);
assert.match(contact,/action="\/contact\/" data-native-cutover="true"/);assert.doesNotMatch(contact,/action="https:\/\/formspree\.io\/f\//);assert.match(contact,/fieldset class="native-inquiry-fields" disabled/);
assert.match(css,/@media\(max-width:680px\)/);
assert.match(css,/focus-visible/);
console.log("PASS: compact homepage, preserved public CMS/SEO/navigation, local notification-only flow, payment and contact links");

assert.match(main,/<a class="front-tile" href="\/events\/">/);
assert.doesNotMatch(main,/<a class="front-tile" href="\/gus-macker\/">/);
assert.match(main,/id="gus-macker-return"/);
for(const heading of ["Tournaments &amp; showcases","Camps","Clinics","Community athletic events"])assert.ok(events.includes("<h3>"+heading+"</h3>"));
assert.match(events,/data-public-cms="event"/);
assert.match(events,/not confirmed schedules or open registrations/);
assert.match(read("sitemap.xml"),/https:\/\/heartlandathleticsgroup\.com\/events\//);

for(const path of ["about","programs","enforcers","partners","recognition","contact"]){const page=read(path+"/index.html");assert.match(page,/class="public-refresh interior-refresh"/);assert.match(page,/public-refresh\.css\?v=3/);assert.match(page,/id="main-content"/);assert.ok(page.includes('href="/events/"'));assert.ok(page.includes('href="/gus-macker/"'));}
assert.ok(contact.indexOf('<form')<contact.indexOf('contact-methods'));
assert.match(contact,/method="POST"/);
for(const field of ["name","email","phone","interest","message"])assert.ok(contact.includes('name="'+field+'"'));
assert.match(read("partners/index.html"),/data-cms-sponsor-list="directory"/);

assert.match(main,/Compete\. Develop\. <span>Inspire\.<\/span>/);
assert.doesNotMatch(main,/<h1>[^<]*<br>/);
assert.match(css,/--header-height:60px/);

assert.match(event,/href="\/subscribe\/email\/\?interest=gus-macker">Notify Me When Registration Opens/);
assert.match(read("enforcers/index.html"),/href="\/subscribe\/email\/\?interest=enforcers"/);
assert.match(contact,/id="interest-form"/);
assert.match(contact,/id="interest-guidance"/);
assert.match(contact,/value="Gus Macker - Quincy business sponsorship"/);
assert.match(read("partners/index.html"),/interest=Gus%20Macker%20-%20Quincy%20business%20sponsorship#interest-form/);

// Phase 1 post-redesign structural SEO and accessibility audit.
for(const file of ["index.html","about/index.html","programs/index.html","events/index.html","enforcers/index.html","partners/index.html","gus-macker/index.html","recognition/index.html","contact/index.html"]){
 const html=read(file),ids=[...html.matchAll(/\bid="([^"]+)"/g)].map(x=>x[1]);
 assert.equal((html.match(/<h1\b/g)||[]).length,1,file+" single primary heading");
 assert.match(html,/<title>[^<]+<\/title>/);assert.match(html,/name="description"/);assert.match(html,/rel="canonical"/);
 assert.equal(ids.length,new Set(ids).size,file+" duplicate IDs");
 for(const [,id] of html.matchAll(/href="#([^"]+)"/g))assert.ok(ids.includes(id),file+" missing anchor "+id);
 for(const [tag] of html.matchAll(/<img\b[^>]*>/gs))assert.match(tag,/\balt=/,file+" missing image alternative");
}
console.log("PASS: nine-page structural SEO/accessibility audit");
