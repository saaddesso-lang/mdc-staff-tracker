-- Renews expired Qiwa contracts and insurance in the same save: an edit, a new employee or an Excel import.
-- The hourly jobs stay, for dates that pass with nobody saving anything.
create or replace function private.renew_after_save() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  today text := (now() at time zone 'Asia/Riyadh')::date::text;
  claims text := current_setting('request.jwt.claims', true);
  sub text := current_setting('request.jwt.claim.sub', true);
begin
  if coalesce(new.qiwa_contract_end ~ '^\d{4}-' and new.qiwa_contract_end < today, false)
     or coalesce(new.medical_insurance_expiry ~ '^\d{4}-' and new.medical_insurance_expiry < today, false) then
    -- The renewal is the system's change, not the signed-in person's: no employee limits apply to it, and it is logged once.
    perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
    perform private.renew_qiwa_contracts(), private.renew_insurance();
    perform set_config('request.jwt.claims', coalesce(claims, ''), true), set_config('request.jwt.claim.sub', coalesce(sub, ''), true);
  end if;
  return null;
end $$;
revoke all on function private.renew_after_save() from public, anon, authenticated;
-- Deferred to the end of the transaction, so an import is complete before anything is renewed.
create constraint trigger staff_renew_after_save
  after insert or update of qiwa_contract_end, contract_duration, medical_insurance_expiry on public.staff
  deferrable initially deferred for each row execute function private.renew_after_save();
