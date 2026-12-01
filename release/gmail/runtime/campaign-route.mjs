// Two exact representations of the same fixed project endpoint. Hosted mode is
// selected by the server entrypoint, never request headers or caller input.
export const CAMPAIGN_PUBLIC_URL="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email";
export const CAMPAIGN_HOSTED_URL="http://unrqbfngcgvqnytxbtgj.supabase.co/hag-campaign-email";
export function campaignRouteMatches(url,hostedRoute=false){return url===(hostedRoute===true?CAMPAIGN_HOSTED_URL:CAMPAIGN_PUBLIC_URL);}
