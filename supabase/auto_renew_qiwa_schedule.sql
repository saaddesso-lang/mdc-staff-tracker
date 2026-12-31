-- Runs every hour, so contracts are renewed just after midnight in Riyadh and soon after an Excel import.
create extension if not exists pg_cron;
select cron.schedule('renew-qiwa-contracts', '1 * * * *', 'select private.renew_qiwa_contracts()');
