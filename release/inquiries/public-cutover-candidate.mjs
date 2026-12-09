// Pure preparation only: does not write files, deploy, enable a gate or call a provider.
const replace=(source,from,to)=>{if(typeof source!=="string"||source.split(from).length!==2)throw Error("Unexpected cutover source");return source.replace(from,to);};
export function preparePublicContact({html,config,mount}){
 if(!html.includes('id="interest-form"')||!html.includes('method="POST"')||html.includes('data-native-cutover'))throw Error("Unexpected contact form");
 const original={html,config,mount};
 html=replace(html,'action="https://formspree.io/f/mrednprl"','action="/contact/" data-native-cutover="true"');
 html=replace(html,'          <input\n            type="hidden"\n            name="_subject"\n            value="New H.A.G. Website Interest Submission"\n          />','          <fieldset class="native-inquiry-fields" disabled>');
 html=replace(html,'<button class="btn btn-primary" type="submit">','<button class="btn btn-primary" type="submit" disabled>');
 html=replace(html,'          <p class="form-note">\n            Your submission will be sent directly to Heartland Athletics Group.\n          </p>','          </fieldset>\n          <noscript><p class="form-note">Secure online inquiries require JavaScript. Please contact info@heartlandathleticsgroup.com directly.</p></noscript>\n          <p class="form-note">Your inquiry is stored securely for H.A.G. staff. Cloudflare Turnstile helps prevent automated abuse. An inquiry does not subscribe you to email or SMS updates.</p>');
 html=replace(html,'role="status" aria-live="polite" hidden></p>','role="status" aria-live="polite">Preparing secure verification. If unavailable, contact info@heartlandathleticsgroup.com.</p>');
 html=replace(html,'<script type="module" src="/release/inquiries/site-mount.mjs?v=6e2"></script>','<link rel="stylesheet" href="/release/inquiries/site-candidate.css?v=6e-public1">\n<script type="module" src="/release/inquiries/site-mount.mjs?v=6e-public1"></script>');
 config=replace(config,'INQUIRY_SITE_ENABLED=false;','INQUIRY_SITE_ENABLED=true;');
 mount=replace(mount,'./site-config.mjs?v=6e2','./site-config.mjs?v=6e-public1');
 return {preview:{html,config,mount},rollback:original};
}
