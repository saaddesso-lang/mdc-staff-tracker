-- Renews an expired Qiwa contract for the same duration as before (contract_duration, in months).
-- It changes the dates in this tracker only, not in the Qiwa platform.
-- Every renewal is logged with the old dates; changed_by is null, which the app shows as an automatic renewal.
-- Records with no end date, "N/A", or no whole number of months are left alone.
create or replace function private.renew_qiwa_contracts(
  today date default (now() at time zone 'Asia/Riyadh')::date) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  s record;
  first_day date;
  new_start date;
  new_end date;
  months int;
  k int;
  renewed int := 0;
begin
  for s in select id, name, qiwa_contract_start, qiwa_contract_end, contract_duration from public.staff
           where qiwa_contract_end ~ '^\d{4}-' and qiwa_contract_end < today::text
             and contract_duration between 1 and 120 and contract_duration = trunc(contract_duration)
           order by no for update loop
    begin
      months := s.contract_duration;
      first_day := s.qiwa_contract_end::date + 1;
      k := 0;
      -- More than one period may have passed. Count from the same first day so month ends do not drift.
      loop
        k := k + 1;
        new_end := (first_day + make_interval(months => months * k))::date - 1;
        exit when new_end >= today;
      end loop;
      new_start := (first_day + make_interval(months => months * (k - 1)))::date;
      update public.staff set qiwa_contract_start = new_start::text, qiwa_contract_end = new_end::text where id = s.id;
      insert into public.staff_changes (staff_id, staff_name, action, changes)
      values (s.id, s.name, 'update', jsonb_build_object(
        'qiwa_contract_start', jsonb_build_array(s.qiwa_contract_start, new_start::text),
        'qiwa_contract_end', jsonb_build_array(s.qiwa_contract_end, new_end::text)));
      renewed := renewed + 1;
    exception when datetime_field_overflow or invalid_datetime_format then
      raise warning 'Contract date of staff % is not a real date', s.id;
    end;
  end loop;
  return renewed;
end $$;
revoke all on function private.renew_qiwa_contracts(date) from public, anon, authenticated;
