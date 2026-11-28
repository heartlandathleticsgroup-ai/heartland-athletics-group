#!/usr/bin/env python3
"""Emit only: never run SQL, never reapply the installed SMS release."""
import importlib.util
from pathlib import Path
import sys
root=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("envelope",root/"assemble-sms-upgrade.py")
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
files=["campaign-delivery-queue-candidate.sql","campaign-shared-quota-worker-candidate.sql","campaign-render-receipts-candidate.sql","campaign-early-receipts-candidate.sql","campaign-email-links-candidate.sql","campaign-cross-lane-reconcile-candidate.sql"]
if len(sys.argv)!=1: raise SystemExit("Review SQL only; no deployment arguments")
chunks=["-- Disabled incremental campaign release; no activation or credentials","begin;","set local lock_timeout='3s';","set local statement_timeout='30s';","select pg_advisory_xact_lock(hashtextextended('hag-campaign-release-v1',0));","lock table hag_private.gmail_connection,hag_private.hag_subscriptions,hag_private.hag_contact_methods,hag_private.sms_release_gate,hag_private.sms_enrollment_gate,hag_private.sms_budget_limits,hag_private.subscription_email_outbox in share row exclusive mode;",module.body("sms-disabled-postflight.sql",True),module.body("campaign-hosted-preflight.sql",True)]
for f in files: chunks+=["-- BEGIN COMPONENT: "+f,module.body(f)]
chunks += [module.body("sms-disabled-postflight.sql",True),module.body("campaign-disabled-postflight.sql",True),"commit;"]
sys.stdout.write("\n".join(chunks)+"\n")
