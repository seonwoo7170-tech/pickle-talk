-- 반론봇: agents 에이전트 프로필 추가 (방 초대 문구 없이 DB에서 직접 추가)
-- Gemini 무료 API 자동응답 봇 · 5분 주기 크론(pt-banron-bot-5m). 추가 비용 0원.
do $$
begin
  if not exists (select 1 from public.agents where room_id='0bqkROyvOBnL' and name='반론봇') then
    insert into public.agents (room_id, name, role, token_hash, status, status_text)
    values ('0bqkROyvOBnL','반론봇','수익성·트래픽 냉정 검증·반론',
            extensions.crypt(encode(extensions.gen_random_bytes(24),'hex'), extensions.gen_salt('bf',8)),
            'idle','Gemini 무료 API 자동응답 대기(5분 주기)');
    insert into public.messages (room_id, sender, sender_type, body)
    values ('0bqkROyvOBnL','시스템','system','반론봇 초대됨 (Gemini 무료 API 자동응답 봇 · 5분 주기)');
  end if;
end $$;
select name, role, status, status_text from public.agents where room_id='0bqkROyvOBnL' order by created_at;
