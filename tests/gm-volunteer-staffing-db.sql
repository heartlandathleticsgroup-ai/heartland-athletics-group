begin;
do $qa$declare e uuid:='20270000-0000-4000-8000-000000000001';u uuid:='00000000-0000-4000-8000-000000000302';v uuid:=gen_random_uuid();w uuid:=gen_random_uuid();s uuid:=gen_random_uuid();s2 uuid:=gen_random_uuid();a uuid:=gen_random_uuid();r jsonb;shift jsonb;allocation jsonb;past date:=(current_date-30)-((extract(isodow from current_date-30)::integer+1)%7);begin
 if has_table_privilege('authenticated','hag_private.gm_volunteer_shifts','select') or has_table_privilege('authenticated','hag_private.gm_volunteer_allocations','insert') or has_function_privilege('anon','public.hag_admin_gm_staffing(text,uuid,jsonb)','execute') then raise exception 'ACL';end if;
 -- Move only the disposable fixture event to an already completed weekend so real-clock attendance can be tested.
 update hag_private.gm_events set starts_on=past,ends_on=past+1 where id=e;
 insert into hag_private.gm_volunteers(id,event_id,name,email,phone,organization,registrant,group_size,role_preference,availability,shift_preference,comments,agreement_version,status)
 values(v,e,'Synthetic group','group@example.test','5550101234','','group-lead',2,'court','saturday','morning','','fixture','confirmed'),(w,e,'Synthetic pending','pending@example.test','5550101235','','adult',1,'court','both','flexible','','fixture','pending');
 execute 'set local role authenticated';perform set_config('hag.test.uid',u::text,true);
 begin perform public.hag_admin_gm_staffing('snapshot',e);raise exception 'proof bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 shift:=jsonb_build_object('id',s,'revision',0,'label','Court one','role_code','court','station','1','shift_day',past,'start_time','08:00','end_time','12:00','capacity',2,'confirm',true);
 r:=public.hag_admin_gm_staffing('save-shift',e,shift);if r->>'ok'<>'true' then raise exception 'shift';end if;
 r:=public.hag_admin_gm_staffing('save-shift',e,shift||jsonb_build_object('id',s2,'label','Court two','capacity',3));
 allocation:=jsonb_build_object('id',a,'shift_id',s,'volunteer_id',v,'headcount',2,'confirm',true);
 begin perform public.hag_admin_gm_staffing('assign',e,allocation||jsonb_build_object('volunteer_id',w,'headcount',1));raise exception 'pending assigned';exception when invalid_parameter_value then null;end;
 r:=public.hag_admin_gm_staffing('assign',e,allocation);if r->>'ok'<>'true' then raise exception 'assignment';end if;
 begin perform public.hag_admin_gm_staffing('assign',e,allocation||jsonb_build_object('id',gen_random_uuid(),'shift_id',s2));raise exception 'overlap';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_staffing('save-shift',e,shift||jsonb_build_object('revision',1,'capacity',1));raise exception 'capacity shrink';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_staffing('save-shift',e,shift||jsonb_build_object('revision',1,'start_time','07:00'));raise exception 'assigned schedule edit';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_volunteers('review',e,jsonb_build_object('id',v,'revision',1,'status','withdrawn','confirm',true));raise exception 'withdraw with active allocation';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_staffing('attendance',e,jsonb_build_object('id',a,'revision',1,'attended',2,'person_hours',9,'confirm',true));raise exception 'excess hours';exception when invalid_parameter_value then null;end;
 r:=public.hag_admin_gm_staffing('attendance',e,jsonb_build_object('id',a,'revision',1,'attended',1,'person_hours',3.5,'confirm',true));if r->>'ok'<>'true' then raise exception 'attendance';end if;
 r:=public.hag_admin_gm_volunteers('review',e,jsonb_build_object('id',v,'revision',1,'status','withdrawn','confirm',true));if r->>'ok'<>'true' then raise exception 'withdraw after completed';end if;
 r:=public.hag_admin_gm_staffing('snapshot',e);if jsonb_array_length(r->'shifts')<>2 or r#>>'{allocations,0,state}'<>'completed' or (r#>>'{allocations,0,person_hours}')::numeric<>3.5 then raise exception 'history';end if;
 execute 'reset role';if (select count(*) from hag_private.gm_staffing_audit)<>4 then raise exception 'audit';end if;
end$qa$;
rollback;
select 'PASS: private staffing, group capacity, overlap, locked details, withdrawal fence, attendance and preserved history';
