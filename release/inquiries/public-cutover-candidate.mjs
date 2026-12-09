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
 html=replace(html,'<script type="module" src="/release/inquiries/site-mount.mjs?v=6e2"></script>','<link rel="stylesheet" href="/release/inquiries/site-candidate.css?v=6e-public2">\n<script type="module" src="/release/inquiries/site-mount.mjs?v=6e-public2"></script>');
 config=replace(config,'INQUIRY_SITE_ENABLED=false;','INQUIRY_SITE_ENABLED=true;');
 mount=replace(mount,'./site-config.mjs?v=6e2','./site-config.mjs?v=6e-public2');
 return {preview:{html,config,mount},rollback:original};
}

// Only the cutover preview changes the privacy notice. Existing consent and SMS wording remain byte-for-byte.
export function prepareInquiryPrivacy(html){
 const rollback=html;
 html=replace(html,"Our existing inquiry form uses Formspree to transmit submissions. An inquiry is not consent to marketing.","Our secure website inquiry form uses Supabase to receive and store submissions. Cloudflare Turnstile verifies that a submission is not automated; it processes technical network and device signals. A short-lived challenge token is validated on our server, and a token digest is retained for replay prevention with a ten-minute cleanup threshold on subsequent admissions. Provider technical logs may have separate retention. The browser may retain only a request reference in session storage to avoid duplicate submissions after an uncertain result. Internal Gmail notifications contain a record reference and authenticated Administration Center link, not the submitted contact details or message. An inquiry is not consent to marketing.");
 html=replace(html,"and Formspree processes existing website inquiries.","Cloudflare provides inquiry bot verification, and Formspree retains previously submitted website inquiries and may be restored during a service rollback.");
 return {preview:html,rollback};
}
