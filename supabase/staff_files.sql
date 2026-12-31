-- Files of each employee (Iqama scan, contract and so on). The bucket is private: a file opens only
-- through a short-lived link that the app requests for a signed-in user who may see that employee.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('staff-files', 'staff-files', false, 10485760, array['image/jpeg', 'application/pdf']);

create table public.staff_files (
  id uuid primary key default gen_random_uuid(),
  -- Null once the employee is deleted. The app then removes the stored file and this row.
  staff_id uuid references public.staff(id) on delete set null,
  -- 'photo' is the employee's profile photo; the newest one is shown
  kind text not null check (kind in ('iqama', 'muqeem', 'ajeer', 'se', 'qiwa', 'insurance', 'other', 'photo')),
  file_name text not null check (length(btrim(file_name)) between 1 and 200),
  path text not null unique,
  size integer not null check (size > 0),
  uploaded_by uuid,
  uploaded_at timestamptz not null default now()
);
create index staff_files_staff_id_idx on public.staff_files (staff_id);

create function private.staff_file_before_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.staff_id is null or new.path !~ ('^' || new.staff_id || '/' || new.kind || '/[0-9a-f-]{36}\.(jpg|pdf)$') then
    raise exception 'The file path does not match the employee' using errcode = '23514';
  end if;
  new.uploaded_by := auth.uid();
  new.uploaded_at := now();
  return new;
end $$;
create trigger staff_file_before_insert before insert on public.staff_files
  for each row execute function private.staff_file_before_insert();

create function private.staff_file_log() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  f public.staff_files := coalesce(new, old);
  who text;
begin
  if auth.uid() is null or f.staff_id is null then return null; end if;
  select coalesce(s.name, p.login_id) into who
  from public.profiles p left join public.staff s on s.id = p.staff_id where p.user_id = auth.uid();
  insert into public.staff_changes (staff_id, staff_name, action, changes, changed_by, changed_by_name)
  select s.id, s.name, 'update',
    jsonb_build_object(case tg_op when 'INSERT' then 'file_added' else 'file_removed' end, jsonb_build_array(f.kind, f.file_name)),
    auth.uid(), who
  from public.staff s where s.id = f.staff_id;
  return null;
end $$;
create trigger staff_file_log after insert or delete on public.staff_files
  for each row execute function private.staff_file_log();
revoke all on function private.staff_file_before_insert(), private.staff_file_log() from public;

-- The supervisor sees, adds and deletes everything. An employee sees and adds their own files only.
alter table public.staff_files enable row level security;
revoke all on public.staff_files from anon, authenticated;
grant select, insert, delete on public.staff_files to authenticated;
grant select, insert, update, delete on public.staff_files to service_role;
create policy files_select on public.staff_files for select to authenticated
  using ((select private.is_admin()) or staff_id = (select private.my_staff_id()));
create policy files_insert on public.staff_files for insert to authenticated
  with check ((select private.is_admin()) or staff_id = (select private.my_staff_id()));
create policy files_delete on public.staff_files for delete to authenticated
  using ((select private.is_admin()));

create policy staff_files_read on storage.objects for select to authenticated
  using (bucket_id = 'staff-files' and ((select private.is_admin())
    or (storage.foldername(name))[1] = (select private.my_staff_id())::text));
create policy staff_files_add on storage.objects for insert to authenticated
  with check (bucket_id = 'staff-files' and ((select private.is_admin())
    or (storage.foldername(name))[1] = (select private.my_staff_id())::text));
-- An employee may only take back an upload that never got its record, such as after a lost connection.
create policy staff_files_remove on storage.objects for delete to authenticated
  using (bucket_id = 'staff-files' and ((select private.is_admin())
    or ((storage.foldername(name))[1] = (select private.my_staff_id())::text
      and not exists (select 1 from public.staff_files f where f.path = objects.name))));

alter publication supabase_realtime add table public.staff_files;
