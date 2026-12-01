#!/usr/bin/env python3
"""Assemble an unapplied atomic SMS upgrade from reviewed candidate files."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent
PRE = ["sms-hosted-preflight.sql", "sms-hosted-dependencies.sql"]
FILES = [
    "consent-release-candidate.sql", "manual-optout-candidate.sql",
    "twilio-consent-candidate.sql", "twilio-dispatch-candidate.sql",
    "twilio-delivery-candidate.sql", "twilio-budget-candidate.sql",
    "twilio-runtime-boundaries-candidate.sql", "twilio-reconciliation-candidate.sql",
    "optout-admin-candidate.sql", "campaign-review-candidate.sql",
    "sms-final-safeguards-candidate.sql", "sms-timezone-candidate.sql",
    "sms-disabled-identities-candidate.sql",
]
def body(name, pre=False):
    s = (ROOT / name).read_text()
    start = "begin read only;" if pre else "begin;"
    end = "rollback;" if pre else "commit;"
    # Only strip the unique top-level transaction lines, never PL/pgSQL blocks.
    lines = s.splitlines()
    starts = [i for i,x in enumerate(lines) if x.strip().lower() == start]
    ends = [i for i,x in enumerate(lines) if x.strip().lower() == end]
    if len(starts)!=1 or len(ends)!=1 or starts[0]>=ends[0] or any(x.strip() and not x.lstrip().startswith("--") for x in lines[ends[0]+1:]):
        raise ValueError("Unexpected transaction envelope: "+name)
    inner = lines[:starts[0]] + lines[starts[0]+1:ends[0]]
    if any(re.match(r"^\s*(?:\\|(?:commit|rollback|begin(?:\s+read\s+only)?|start\s+transaction)\s*;)",x,re.I) for x in inner):
        raise ValueError("Unexpected transaction or psql command: "+name)
    return "\n".join(inner)

def assemble():
    chunks = ["-- REVIEW ONLY: atomic disabled SMS upgrade. No credential or activation SQL.",
              "begin;", "set local lock_timeout='3s';", "set local statement_timeout='30s';",
              "select pg_advisory_xact_lock(hashtextextended('hag-sms-release-v1',0));",
              # Lock baseline writes before checking emptiness; fail fast if busy.
              "lock table hag_private.gmail_connection,hag_private.hag_subscriptions,hag_private.hag_contact_methods,hag_private.sport_preferences,hag_private.sport_consent_events,hag_private.subscription_email_outbox in share row exclusive mode;"]
    for name in PRE + FILES:
        chunks += ["-- BEGIN COMPONENT: "+name, body(name,name in PRE)]
    chunks += [body("sms-disabled-postflight.sql", True)]
    chunks += ["""do $postflight$
begin
 if exists(select 1 from hag_private.sms_enrollment_gate where enabled)
 or exists(select 1 from hag_private.sms_release_gate where enabled)
 or exists(select 1 from hag_private.sms_budget_limits where daily_segments<>0 or monthly_segments<>0)
 or exists(select 1 from hag_private.gmail_connection where enabled)
 or exists(select 1 from pg_roles where rolname like 'hag_sms_%' and rolcanlogin)
 then raise exception 'Disabled release invariant failed';end if;
end $postflight$;""","commit;"]
    return "\n".join(chunks)+"\n"
if __name__ == "__main__":
    if len(sys.argv)!=1:
        raise SystemExit("No deployment arguments supported; emits review SQL only.")
    sys.stdout.write(assemble())
