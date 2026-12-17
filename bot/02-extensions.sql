create extension if not exists pg_cron;
create extension if not exists pg_net;
select extname, extversion, nspname
from pg_extension e join pg_namespace n on n.oid = e.extnamespace
where extname in ('pg_cron','pg_net')
order by extname;
