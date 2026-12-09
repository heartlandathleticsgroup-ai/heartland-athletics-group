-- Emergency containment for ONLY the inquiry subsystem, after installation.
-- Preserve all submitted records and held/accepted notification evidence.
begin;
update hag_private.native_inquiry_scheduler_gate set enabled=false where singleton;
update hag_private.native_inquiry_dispatch_gate set enabled=false where singleton;
update hag_private.native_inquiry_gate set enabled=false,public_enabled=false,pilot_request=null,pilot_expires_at=null where singleton;
delete from hag_private.native_inquiry_wake_slot;
update hag_private.native_inquiry_machine_lanes set enabled=false;
commit;
-- Restore Formspree action from prior reviewed contact page if cutover occurred.
-- No changes to existing Gmail, campaign, SMS, auth or AI roles/gates.
