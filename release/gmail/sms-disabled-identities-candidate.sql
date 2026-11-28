-- Review-only addition: passwordless NOLOGIN identities, no credential provisioning.
begin;
create role hag_sms_intake_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_sms_inbound_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_sms_receipts_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_sms_dispatch_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_sms_intake to hag_sms_intake_login;
grant hag_sms_inbound to hag_sms_inbound_login;
grant hag_sms_receipts to hag_sms_receipts_login;
grant hag_sms_dispatch to hag_sms_dispatch_login;
commit;
