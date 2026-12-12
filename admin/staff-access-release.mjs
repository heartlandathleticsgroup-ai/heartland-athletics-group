// Separate future release; no enrollment or delegated access in this candidate.
export const STAFF_ACCESS_RELEASED=false;
// Native Auth signup and provider invitations require separate hosted acceptance/configuration.
export const STAFF_ENROLLMENT_RELEASED=false;
export const STAFF_INVITATIONS_RELEASED=false;
// Set only to the separately verified public Turnstile site key; never a secret.
export const STAFF_CAPTCHA_SITE_KEY="";

// Read-only owner dashboard: installed dormant database; delegated release remains closed.
export const STAFF_OWNER_PREVIEW_RELEASED=true;
