# MDC Staff Tracker

A single-page app (`index.html`) for tracking employee documents and expiry dates, backed by Supabase.

- `supabase/schema.sql`: tables, roles, row-level security, change log
- `supabase/auto_renew_*.sql`: automatic renewal (at once on save or import, and hourly) of expired Qiwa contracts and medical insurance, in this tracker only
- `supabase/staff_files.sql`: private storage for each employee's files, and who may see them
- `supabase/functions/manage-account`: creates, resets and disables employee logins (supervisor only)

This repository is public. Never commit employee data, exported Excel files, password lists or Supabase secret keys.
The publishable key in `index.html` is meant to be public; database rules decide who can read what.
