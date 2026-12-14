import assert from "node:assert/strict";
import {normalizeNANPPhone,normalizeUSPhone,numberCountry,CANADIAN_ZONES,canadianTimezonePrepared} from "../subscribe/us-phone.mjs";
import {readFileSync} from "node:fs";
const codes="204 226 236 249 250 257 263 289 306 343 354 365 367 368 382 403 416 418 428 431 437 438 450 468 474 506 514 519 548 579 581 584 587 604 613 639 647 672 683 705 709 742 753 778 780 782 807 819 825 867 873 879 902 905 942".split(" ");
for(const c of codes){assert.equal(numberCountry(c+"5550123"),"CA");assert.equal(normalizeNANPPhone(c+"5550123"),"+1"+c+"5550123");assert.equal(normalizeUSPhone(c+"5550123"),null);}
for(const c of ["242","876","809","787","833","273","568","851"])assert.equal(normalizeNANPPhone(c+"5550123"),null);
assert.equal(normalizeNANPPhone("(416) 555-0123"),"+14165550123");
assert.equal(numberCountry("2175550123"),"US");
assert.equal(Object.keys(CANADIAN_ZONES).length,13);assert.ok(canadianTimezonePrepared("NL","America/St_Johns"));assert.ok(canadianTimezonePrepared("BC","America/Vancouver"));assert.ok(!canadianTimezonePrepared("ON","America/St_Johns"));
const read=p=>readFileSync(new URL("../"+p,import.meta.url),"utf8");
assert.ok(read("release/sms/ca-geography-candidate.sql").includes("'"+codes.join(" ")+"'"));
assert.ok(read("subscribe/signup.mjs").includes("SMS_RELEASE_ENABLED=false"));
assert.ok(read("admin/sms-recipient-timezone.mjs").includes('if(numberCountry(dest)==="CA")'));
console.log("PASS: 55 Canadian NPAs, future/foreign prefixes excluded, Canadian jurisdiction/timezone registry and closed admission");
