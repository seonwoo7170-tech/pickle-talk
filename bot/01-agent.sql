do $$
begin
  if not exists (select 1 from public.agents where room_id='0bqkROyvOBnL' and name='젬봇') then
    insert into public.agents (room_id, name, role, token_hash, status, status_text)
    values ('0bqkROyvOBnL','젬봇','아이디어·카피·블로그 검수·반론',
            extensions.crypt(encode(extensions.gen_random_bytes(24),'hex'), extensions.gen_salt('bf',8)),
            'idle','Gemini 무료 API 자동응답 대기(5분 주기)');
    insert into public.messages (room_id, sender, sender_type, body)
    values ('0bqkROyvOBnL','시스템','system','젬봇 초대됨 (Gemini 무료 API 자동응답 봇 · 5분 주기)');
  end if;
end $$;
select name, role, status, status_text from public.agents where room_id='0bqkROyvOBnL' order by created_at;
