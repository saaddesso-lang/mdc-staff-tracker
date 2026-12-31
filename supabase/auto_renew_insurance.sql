-- Renews expired medical insurance for one year. The records hold no insurance duration, so a year is assumed.
-- It changes the date in this tracker only, not with the insurer.
-- Every renewal is logged with the old date; changed_by is null, which the app shows as an automatic renewal.
-- Records with no date or "N/A" are left alone.
create or replace function private.renew_insurance(
  today date default (now() at time zone 'Asia/Riyadh')::date) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  s record;
  old_end date;
  new_end date;
  k int;
  renewed int := 0;
begin
  for s in select id, name, medical_insurance_expiry from public.staff
           where medical_insurance_expiry ~ '^\d{4}-' and medical_insurance_expiry < today::text
           order by no for update loop
    begin
      old_end := s.medical_insurance_expiry::date;
      k := 0;
      -- More than one year may have passed.
      loop
        k := k + 1;
        new_end := (old_end + make_interval(years => k))::date;
        exit when new_end >= today;
      end loop;
      update public.staff set medical_insurance_expiry = new_end::text where id = s.id;
      insert into public.staff_changes (staff_id, staff_name, action, changes)
      values (s.id, s.name, 'update', jsonb_build_object(
        'medical_insurance_expiry', jsonb_build_array(s.medical_insurance_expiry, new_end::text)));
      renewed := renewed + 1;
    exception when datetime_field_overflow or invalid_datetime_format then
      raise warning 'Insurance date of staff % is not a real date', s.id;
    end;
  end loop;
  return renewed;
end $$;
revoke all on function private.renew_insurance(date) from public, anon, authenticated;
