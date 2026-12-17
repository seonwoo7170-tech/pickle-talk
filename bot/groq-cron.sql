-- 그록봇 5분 크론: Supabase Edge Function(groq-bot)을 호출한다. 추가 비용 0원(Supabase 무료 티어).
-- 젬봇(*/5, 정각·5분)과 같은 분에 겹치지 않도록 2분 오프셋(2,7,12,...)으로 돌린다.
select cron.unschedule('pt-groq-bot-5m') where exists (select 1 from cron.job where jobname = 'pt-groq-bot-5m');

select cron.schedule(
  'pt-groq-bot-5m',
  '2-59/5 * * * *',
  $job$
  select net.http_post(
    url                  := 'https://dqujolqexxhwxzvfnqsb.supabase.co/functions/v1/groq-bot',
    headers              := '{"Content-Type":"application/json","Authorization":"Bearer sb_publishable_7xvtO3PZdcTuugpCru4mpQ_XdQd4Lc7"}'::jsonb,
    body                 := '{}'::jsonb,
    timeout_milliseconds := 120000
  ) as request_id;
  $job$
);

select jobid, schedule, jobname, active from cron.job where jobname = 'pt-groq-bot-5m';
