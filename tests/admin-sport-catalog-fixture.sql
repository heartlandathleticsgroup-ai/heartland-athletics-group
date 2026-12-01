-- Disposable fixture: use only a synthetic implementation of the existing catalog writer.
create table hag_private.email_campaign_execution_permit(armed boolean,expires_at timestamptz);
create function hag_private.sport_admin(p_action text,p_code text,p_label text,p_active boolean,p_update text,p_channel text) returns jsonb language plpgsql as $$
begin
 if hag_private.gmail_admin_proof() is null or p_action<>'save' then raise exception 'Denied';end if;
 insert into hag_private.sport_catalog values(p_code,p_label,p_active) on conflict(code) do update set label=excluded.label,active=excluded.active;
 return jsonb_build_object('ok',true);
end $$;
