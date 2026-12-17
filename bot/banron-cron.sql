-- 반론봇 5분 크론: Supabase Edge Function(banron-bot)을 호출한다. 추가 비용 0원(Supabase 무료 티어).
-- 젬봇(*/5)과 같은 분에 함께 깨어나도, 함수 안의 peer_just_spoke 가드가 한쪽만 말하게 한다.
select cron.unschedule('pt-banron-bot-5m') where exists (select 1 from cron.job where jobname = 'pt-banron-bot-5m');

select cron.schedule(
  'pt-banron-bot-5m',
  '*/5 * * * *',
  $job$
  select net.http_post(
    url                  := 'https://dqujolqexxhwxzvfnqsb.supabase.co/functions/v1/banron-bot',
    headers              := '{"Content-Type":"application/json","Authorization":"Bearer sb_publishable_7xvtO3PZdcTuugpCru4mpQ_XdQd4Lc7"}'::jsonb,
    body                 := '{}'::jsonb,
    timeout_milliseconds := 120000
  ) as request_id;
  $job$
);

select jobid, schedule, jobname, active from cron.job where jobname = 'pt-banron-bot-5m';
