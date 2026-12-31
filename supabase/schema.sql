-- MDC Staff Tracker: tables, roles, row-level security, change log, live updates.

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

create table public.staff (
  id uuid primary key default gen_random_uuid(),
  no integer,
  name text not null check (btrim(name) <> ''),
  iqama_no text unique,
  sponsor text,
  nationality text,
  prev_iqama_expiry text,
  iqama_expiry text,
  iqama_validity_months numeric,
  muqeem_expiry text,
  ajeer_expiry text,
  prev_se_id_expiry text,
  se_id_expiry text,
  se_id_validity_months numeric,
  se_id_status text,
  qiwa_contract_start text,
  qiwa_contract_end text,
  contract_duration numeric,
  medical_insurance_expiry text,
  blood_type text,
  work_permit_sr text,
  safety_nebosh text,
  phone text,
  notes text,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  -- The workbook uses "N/A" for documents that do not apply, so dates are ISO text or N/A.
  constraint staff_dates_valid check (
    concat_ws(',', prev_iqama_expiry, iqama_expiry, muqeem_expiry, ajeer_expiry, prev_se_id_expiry,
      se_id_expiry, qiwa_contract_start, qiwa_contract_end, medical_insurance_expiry)
    ~ '^((\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])|N/A)(,(\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])|N/A))*)?$'
  )
);

create table public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'employee' check (role in ('admin', 'employee')),
  login_id text not null unique,
  staff_id uuid unique references public.staff(id) on delete set null,
  active boolean not null default true,
  must_change_password boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.staff_changes (
  id bigint generated always as identity primary key,
  staff_id uuid,
  staff_name text,
  action text not null check (action in ('insert', 'update', 'delete')),
  changes jsonb,
  changed_by uuid,
  changed_by_name text,
  changed_at timestamptz not null default now()
);
create index staff_changes_changed_at_idx on public.staff_changes (changed_at desc);

-- Role helpers. A disabled account loses access at once, even with a live session.
create function private.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where user_id = auth.uid() and role = 'admin' and active)
$$;
create function private.my_staff_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select staff_id from public.profiles where user_id = auth.uid() and active
$$;

create function private.staff_before_write() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  -- What an employee may change on their own record. Everything else is supervisor only.
  editable constant text[] := array['phone', 'blood_type', 'notes', 'iqama_expiry', 'muqeem_expiry',
    'ajeer_expiry', 'se_id_expiry', 'qiwa_contract_end', 'medical_insurance_expiry'];
begin
  if tg_op = 'UPDATE' and auth.uid() is not null and not private.is_admin()
     and (to_jsonb(new) - editable) is distinct from (to_jsonb(old) - editable) then
    raise exception 'Only the supervisor can change this field' using errcode = '42501';
  end if;
  if tg_op = 'INSERT' and new.no is null then
    select coalesce(max(no), 0) + 1 into new.no from public.staff;
  end if;
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;
create trigger staff_before_write before insert or update on public.staff
  for each row execute function private.staff_before_write();

create function private.staff_log_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  diff jsonb;
  who text;
begin
  -- SQL run from the dashboard (first data load) is not a team update.
  if auth.uid() is null then return null; end if;
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(n.key, jsonb_build_array(o.value, n.value)) into diff
    from jsonb_each(to_jsonb(new)) n join jsonb_each(to_jsonb(old)) o using (key)
    where n.value is distinct from o.value and n.key not in ('no', 'updated_at', 'updated_by');
    if diff is null then return null; end if;
  end if;
  select coalesce(s.name, p.login_id) into who
  from public.profiles p left join public.staff s on s.id = p.staff_id where p.user_id = auth.uid();
  insert into public.staff_changes (staff_id, staff_name, action, changes, changed_by, changed_by_name)
  values (coalesce(new.id, old.id), coalesce(new.name, old.name), lower(tg_op), diff, auth.uid(), who);
  return null;
end $$;
create trigger staff_log_change after insert or update or delete on public.staff
  for each row execute function private.staff_log_change();

-- Removing an employee removes their login too.
create function private.staff_remove_account() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from auth.users u using public.profiles p
  where p.user_id = u.id and p.staff_id = old.id and p.role = 'employee';
  return old;
end $$;
create trigger staff_remove_account before delete on public.staff
  for each row execute function private.staff_remove_account();

revoke all on all functions in schema private from public;
grant execute on function private.is_admin(), private.my_staff_id() to authenticated;

-- Access rules
alter table public.staff enable row level security;
alter table public.profiles enable row level security;
alter table public.staff_changes enable row level security;

revoke all on public.staff, public.profiles, public.staff_changes from anon, authenticated;
grant select, insert, update, delete on public.staff to authenticated;
grant select on public.profiles, public.staff_changes to authenticated;
grant select, insert, update, delete on public.staff, public.profiles, public.staff_changes to service_role;

create policy staff_select on public.staff for select to authenticated
  using ((select private.is_admin()) or id = (select private.my_staff_id()));
create policy staff_update on public.staff for update to authenticated
  using ((select private.is_admin()) or id = (select private.my_staff_id()))
  with check ((select private.is_admin()) or id = (select private.my_staff_id()));
create policy staff_insert on public.staff for insert to authenticated
  with check ((select private.is_admin()));
create policy staff_delete on public.staff for delete to authenticated
  using ((select private.is_admin()));
create policy profiles_select on public.profiles for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));
create policy changes_select on public.staff_changes for select to authenticated
  using ((select private.is_admin()));

create function public.password_changed() returns void
language sql security definer set search_path = '' as $$
  update public.profiles set must_change_password = false where user_id = auth.uid()
$$;

-- Excel import. Matches existing people by Iqama number (or by name when either side has none),
-- so their accounts stay linked. People missing from the file are deleted. dry_run only counts.
create function public.import_staff(rows jsonb, dry_run boolean default true) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare
  r public.staff;
  match_id uuid;
  kept uuid[] := '{}';
  added int := 0;
  updated int := 0;
  removed int;
begin
  if not private.is_admin() then
    raise exception 'Supervisor only' using errcode = '42501';
  end if;
  if jsonb_typeof(rows) is distinct from 'array' or jsonb_array_length(rows) = 0 then
    raise exception 'The file has no employees';
  end if;
  for r in select * from jsonb_populate_recordset(null::public.staff, rows) loop
    match_id := null;
    if r.iqama_no is not null then
      select s.id into match_id from public.staff s where s.iqama_no = r.iqama_no and s.id <> all(kept);
    end if;
    if match_id is null then
      select s.id into match_id from public.staff s
      where lower(btrim(s.name)) = lower(btrim(r.name)) and (s.iqama_no is null or r.iqama_no is null)
        and s.id <> all(kept)
      order by s.no limit 1;
    end if;
    if match_id is null then
      added := added + 1;
      if not dry_run then
        insert into public.staff (no, name, iqama_no, sponsor, nationality, prev_iqama_expiry, iqama_expiry, iqama_validity_months, muqeem_expiry, ajeer_expiry, prev_se_id_expiry, se_id_expiry, se_id_validity_months, se_id_status, qiwa_contract_start, qiwa_contract_end, contract_duration, medical_insurance_expiry, blood_type, work_permit_sr, safety_nebosh, phone, notes) values (r.no, r.name, r.iqama_no, r.sponsor, r.nationality, r.prev_iqama_expiry, r.iqama_expiry, r.iqama_validity_months, r.muqeem_expiry, r.ajeer_expiry, r.prev_se_id_expiry, r.se_id_expiry, r.se_id_validity_months, r.se_id_status, r.qiwa_contract_start, r.qiwa_contract_end, r.contract_duration, r.medical_insurance_expiry, r.blood_type, r.work_permit_sr, r.safety_nebosh, r.phone, r.notes) returning id into match_id;
        kept := kept || match_id;
      end if;
    else
      kept := kept || match_id;
      if exists (select 1 from public.staff s where s.id = match_id
                 and (s.no, s.name, s.iqama_no, s.sponsor, s.nationality, s.prev_iqama_expiry, s.iqama_expiry, s.iqama_validity_months, s.muqeem_expiry, s.ajeer_expiry, s.prev_se_id_expiry, s.se_id_expiry, s.se_id_validity_months, s.se_id_status, s.qiwa_contract_start, s.qiwa_contract_end, s.contract_duration, s.medical_insurance_expiry, s.blood_type, s.work_permit_sr, s.safety_nebosh, s.phone, s.notes) is distinct from (r.no, r.name, r.iqama_no, r.sponsor, r.nationality, r.prev_iqama_expiry, r.iqama_expiry, r.iqama_validity_months, r.muqeem_expiry, r.ajeer_expiry, r.prev_se_id_expiry, r.se_id_expiry, r.se_id_validity_months, r.se_id_status, r.qiwa_contract_start, r.qiwa_contract_end, r.contract_duration, r.medical_insurance_expiry, r.blood_type, r.work_permit_sr, r.safety_nebosh, r.phone, r.notes)) then
        updated := updated + 1;
        if not dry_run then
          update public.staff set no = r.no, name = r.name, iqama_no = r.iqama_no, sponsor = r.sponsor, nationality = r.nationality, prev_iqama_expiry = r.prev_iqama_expiry, iqama_expiry = r.iqama_expiry, iqama_validity_months = r.iqama_validity_months, muqeem_expiry = r.muqeem_expiry, ajeer_expiry = r.ajeer_expiry, prev_se_id_expiry = r.prev_se_id_expiry, se_id_expiry = r.se_id_expiry, se_id_validity_months = r.se_id_validity_months, se_id_status = r.se_id_status, qiwa_contract_start = r.qiwa_contract_start, qiwa_contract_end = r.qiwa_contract_end, contract_duration = r.contract_duration, medical_insurance_expiry = r.medical_insurance_expiry, blood_type = r.blood_type, work_permit_sr = r.work_permit_sr, safety_nebosh = r.safety_nebosh, phone = r.phone, notes = r.notes where id = match_id;
        end if;
      end if;
    end if;
  end loop;
  select count(*) into removed from public.staff s where s.id <> all(kept);
  if not dry_run then
    delete from public.staff s where s.id <> all(kept);
  end if;
  return jsonb_build_object('added', added, 'updated', updated, 'removed', removed);
end $$;

revoke all on function public.password_changed(), public.import_staff(jsonb, boolean) from public, anon;
grant execute on function public.password_changed(), public.import_staff(jsonb, boolean) to authenticated;

alter publication supabase_realtime add table public.staff, public.staff_changes, public.profiles;
