# MDC Staff Tracker

A single-page app (`index.html`) for tracking employee documents and expiry dates, backed by Supabase.

- `supabase/schema.sql`: tables, roles, row-level security, change log
- `supabase/auto_renew_qiwa.sql` and `auto_renew_qiwa_schedule.sql`: hourly automatic renewal of expired Qiwa contracts, in this tracker only
- `supabase/functions/manage-account`: creates, resets and disables employee logins (supervisor only)

This repository is public. Never commit employee data, exported Excel files, password lists or Supabase secret keys.
The publishable key in `index.html` is meant to be public; database rules decide who can read what.
