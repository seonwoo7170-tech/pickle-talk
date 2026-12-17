-- 젬봇 5분 크론: Supabase Edge Function(gem-bot)을 호출한다. 추가 비용 0원(Supabase 무료 티어).
select cron.unschedule('pt-gem-bot-5m') where exists (select 1 from cron.job where jobname = 'pt-gem-bot-5m');

select cron.schedule(
  'pt-gem-bot-5m',
  '*/5 * * * *',
  $job$
  select net.http_post(
    url                  := 'https://dqujolqexxhwxzvfnqsb.supabase.co/functions/v1/gem-bot',
    headers              := '{"Content-Type":"application/json","Authorization":"Bearer sb_publishable_7xvtO3PZdcTuugpCru4mpQ_XdQd4Lc7"}'::jsonb,
    body                 := '{}'::jsonb,
    timeout_milliseconds := 120000
  ) as request_id;
  $job$
);

select jobid, schedule, jobname, active from cron.job where jobname = 'pt-gem-bot-5m';
