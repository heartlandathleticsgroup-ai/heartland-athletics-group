-- Run after eight separate PostgreSQL sessions compete for one authorization.
do $$begin
 if (select count(*) from launch_fixture.attempt)<>1 or (select remaining from launch_fixture.quota)<>0 or not exists(select 1 from launch_fixture.confirmation where id=11 and state='claimed') or not exists(select 1 from launch_fixture.confirmation where id=10 and state='cancelled') or not exists(select 1 from launch_fixture.confirmation where id=20 and state='queued') then raise exception 'Exactly-once or isolation invariant failed';end if;
 if launch_fixture.claim(1,1,11,'fixture-template','2026-12-15 16:02Z') then raise exception 'Replay admitted';end if;
 if launch_fixture.marketing_evidence(1) then raise exception 'Claim treated as delivery';end if;
end$$;
-- Synthetic receipt states only: verify equivalence of first-time and renewal evidence.
update launch_fixture.confirmation set state='delivered',receipt_proven=true where id in (11,30);
do $$begin
 if not launch_fixture.marketing_evidence(1) or not launch_fixture.marketing_evidence(3) or launch_fixture.marketing_evidence(2) or launch_fixture.marketing_evidence(4) then raise exception 'Common delivery evidence failed';end if;
end$$;
update launch_fixture.recipient set revision=2 where id=3;
update launch_fixture.recipient set suppressed=true where id=1;
do $$begin if launch_fixture.marketing_evidence(1) or launch_fixture.marketing_evidence(3) then raise exception 'STOP or current revision failed';end if;end$$;
\echo PASS: exactly one competing claim, no fallback, cancelled history preserved, common initial/renewal delivery evidence
