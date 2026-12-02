# Phase 5 — Analytics & Performance

Status: FOUNDATION DRAFT — no new production tracking authorized or enabled.
Baseline: main merge d12f81025d6fba8fa3a283549fe13955c1ea455e (Phase 4 public AI release). December 2, 2026 Central.
Operating constraints: zero additional expense; no significant publication without review; preserve existing AI, communications, CMS, Formspree, authentication, payments, and privacy safeguards.

## 5A — Baseline and measurement inventory

Repository inspection: homepage, Gus Macker, Enforcers, partners, contact, subscription and privacy pages and admin shell reviewed; no analytics provider beacon found in sampled page source; shared main.js contains no analytics markers. Cloudflare account Web Analytics site listing returned zero sites. Existing Search Console verification is reported from Phase 1; current Search Console data and property access not independently verified here. No invented traffic/conversion baseline.
Canonical host: https://heartlandathleticsgroup.com. Public sitemap lists nine informational pages: /, /about/, /enforcers/, /gus-macker/, /programs/, /partners/, /recognition/, /contact/, /events/.
Existing contact form submits to Formspree; email signup uses the existing protected Supabase workflow. Gus Macker notification signup is not team registration. The AI public route has its own bounded usage controls; do not repurpose security admission records for analytics.

## 5B — Traffic and SEO

Proposed provider: free Cloudflare Web Analytics manual beacon on reviewed public informational pages only, no DNS/proxy changes, advertising tags, cookies for cross-site tracking, or paid service. Review provider current collection/retention and privacy notice before enabling. Exclude contact/form pages initially, admin, subscriptions, preferences, confirmation/unsubscribe, legal pages, sensitive or token-bearing URLs. Reject query-bearing pages for any new custom event collector; do not transmit raw URL, query string, referrer path, search text, identity or visitor payload. Provider behavior must be separately verified before publication; do not claim provider receives no technical data. No tracking active by this draft.
Google Search Console: report aggregate search clicks, impressions, CTR and position by page; queries reviewed only in native console or redacted aggregate reports. Use 28-day and previous 28-day comparable windows; mark reporting lag, missing data, source timezone and small samples.
References: https://developers.cloudflare.com/web-analytics/about/ ; https://developers.cloudflare.com/web-analytics/data-metrics/data-origin-and-collection/ ; https://support.google.com/webmasters/answer/7576553

## 5C — Engagement and conversion

Measure aggregate page views and navigation to program interest, sponsorship, facility, Gus Macker registration notifications and email updates. Clicks indicate interest, not submissions. Count accepted inquiries only from authoritative Formspree records; accepted new email enrollments from existing authorized admin aggregate data, distinguishing duplicate/update requests and opt-outs. Count official registrations only from authorized registration-provider totals when available. No message bodies, contact details, minor information, raw AI prompts, bot tokens, IP addresses or persistent visitor IDs in the H.A.G. analytics dataset. Do not correlate private records with individual browsing sessions. No test submissions or marketing messages to real people. If cross-source counts are not comparable, show separate totals rather than a purported conversion rate.

## 5D — Administration Center reporting

Candidate read-only Analytics & Performance panel with source, period, comparison, freshness, coverage and unavailable status; no new privileged grants or provider secrets in browser. Initially use verified aggregate exports or already-authorized aggregate read paths. Dashboard metrics: search visibility, site traffic, page engagement, actual inquiries by approved business category, new email subscriptions, Gus Macker interest, AI aggregate usage and performance. Show missing as unavailable rather than zero. Distinguish source-specific counts and operational quotas from marketing traffic.

## 5E — Continuous improvement

Baseline mobile/desktop lab checks and field Core Web Vitals separately. Compare changes against prior comparable windows; prioritize accessibility, content relevance, clear calls to action and performance. Preserve canonical URLs, sitemap and existing production safeguards. Review weekly during early rollout, monthly when stable. No new automation or recurring resource provisioned in this draft.

## Release gates

Verify provider Free plan and configuration, privacy disclosure and scope, excluded-page/network checks, current consent obligations, no raw personal data, no changes to existing functionality, exact-head regression tests, owner approval of significant new collection, and live delivery verification. Rollback removes only the new analytics beacon/configuration. No production analytics or external resources changed in 5A.


## Phase 5B implementation — December 2, 2026
Owner authorized free analytics, privacy safeguards and independent development. Cloudflare Web Analytics site created for apex host heartlandathleticsgroup.com, manual installation (auto_install false), site tag fc49bd7ebf86494eabadf323648f0212. Readback verified. No DNS, hosting, billing, AI, or communications changes. Public site token is intentionally browser-visible and not an account API credential. Loader only on seven exact public routes (home, about, events, programs, enforcers, gus-macker, partners). Contact, recognition, private/admin, subscriptions, legal and all other routes excluded; query/fragment-bearing URLs and unsafe referrers excluded, DNT/GPC honored, navigation URL checked, no iframe tracking. Provider reports page-load identifier, approved page/referrer URLs and timing data; IP discarded at edge per provider. Documented limitations: manual beacon not version-pinnable/SRI-supported; analytics may be blocked or sampled, provider handling not independently audited. COPPA internal-operations basis limited to website functioning, not individual profiling or behavioral advertising. No tracking of children as people, form contents, questions, security digests or visitor journeys. Privacy notice amended. Source: https://developers.cloudflare.com/speed/observatory/rum-beacon/ and https://developers.cloudflare.com/web-analytics/faq/ and FTC COPPA FAQs. This is not legal certification.
Search Console source is separately owner-authenticated: current property report and index totals not available to this integration. Use Search results Web, last 28 complete days vs prior 28 days, property-level totals (clicks/impressions/CTR/position); Pacific Time source; no raw search query export needed. No invented historic traffic or search totals. Cloudflare source begins with first valid received beacon; not retroactive. Custom events unsupported by Cloudflare Web Analytics per current FAQ. No browser click tracking added. Engagement and conversion reports should use authoritative aggregate operational counts, not inferred individual attribution. No new paid connector needed.
