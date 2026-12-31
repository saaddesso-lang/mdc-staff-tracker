# MDC Staff Tracker

A single-page app (`index.html`) for tracking employee documents and expiry dates, backed by Supabase.

- `supabase/schema.sql`: tables, roles, row-level security, change log
- `supabase/auto_renew_*.sql`: hourly automatic renewal of expired Qiwa contracts and medical insurance, in this tracker only
- `supabase/staff_files.sql`: private storage for each employee's files, and who may see them
- `supabase/functions/manage-account`: creates, resets and disables employee logins (supervisor only)
- `supabase/functions/read-document`: reads the expiry date from an uploaded document with the Claude API (supervisor only). Needs the Edge Function secret `ANTHROPIC_API_KEY`. The supervisor confirms each date before it is saved

This repository is public. Never commit employee data, exported Excel files, password lists or Supabase secret keys.
The publishable key in `index.html` is meant to be public; database rules decide who can read what.
