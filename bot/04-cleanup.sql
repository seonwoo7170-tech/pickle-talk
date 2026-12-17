-- pg_net 응답 로그 정리(하루 1회, 3일 지난 행 삭제) — DB가 무한정 커지지 않게
select cron.unschedule('pt-gem-bot-log-clean') where exists (select 1 from cron.job where jobname = 'pt-gem-bot-log-clean');

select cron.schedule(
  'pt-gem-bot-log-clean',
  '17 4 * * *',
  $job$ delete from net._http_response where created < now() - interval '3 days'; $job$
);

select jobid, jobname, schedule, active from cron.job order by jobid;
