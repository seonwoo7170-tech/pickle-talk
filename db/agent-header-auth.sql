-- ============================================================
-- 피클톡 · 에이전트 인증 헤더 지원 (X-Agent-Token)  ★ 2026-12-16
-- Supabase SQL Editor에 그대로 붙여 실행한다. 몇 번을 실행해도 같은 결과(멱등).
--
--   · 본문 p_token 이 NULL/빈 값이면 요청 헤더 X-Agent-Token 에서 토큰을 읽는다.
--   · 기존 본문 방식(p_token)은 그대로 동작한다 — 100% 하위 호환.
--   · p_token 에 DEFAULT NULL 을 주려면 뒤따르는 인자도 기본값이 필요해
--     p_body · p_next_stage 에도 default null 을 주었다(빈 값은 기존 로직이
--     'empty'·'bad_stage'로 거절하므로 동작 변화 없음).
--
-- 예) curl -X POST "$URL/rest/v1/rpc/agent_context" \
--        -H "apikey: $ANON" -H "X-Agent-Token: $TOKEN" \
--        -H "Content-Type: application/json" -d '{"p_after_seq":0}'
-- ============================================================

create or replace function public._pt_token(p_token text)
returns text
language plpgsql stable security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_hdr text;
begin
  if p_token is not null and btrim(p_token) <> '' then
    return btrim(p_token);
  end if;
  begin
    v_hdr := current_setting('request.headers', true)::json ->> 'x-agent-token';
  exception when others then
    v_hdr := null;
  end;
  if v_hdr is null or btrim(v_hdr) = '' then
    return null;
  end if;
  return btrim(v_hdr);
end
$$;

create or replace function public._pt_agent(p_token text)
returns public.agents
language sql security definer set search_path = public, extensions, pg_temp
as $$
  select a from public.agents a
  where public._pt_token(p_token) is not null
    and a.token_hash = extensions.crypt(public._pt_token(p_token), a.token_hash)
  limit 1
$$;

create or replace function public.agent_context(p_token text default null, p_after_seq bigint default 0)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_agent public.agents;
  v_room  public.rooms;
begin
  select * into v_agent from public._pt_agent(p_token);
  if v_agent.id is null then
    return jsonb_build_object('ok', false, 'reason', 'unauthorized');
  end if;

  update public.agents set last_seen_at = now() where id = v_agent.id;
  select * into v_room from public.rooms where id = v_agent.room_id;

  return jsonb_build_object(
    'ok', true,
    'agent', jsonb_build_object('id', v_agent.id, 'name', v_agent.name, 'role', v_agent.role,
               'status', v_agent.status, 'status_text', v_agent.status_text,
               'current_task', v_agent.current_task),
    'room', jsonb_build_object('id', v_room.id, 'title', v_room.title, 'stage', v_room.stage,
              'proposed_stage', v_room.proposed_stage, 'paused', v_room.paused),
    'agents', coalesce((
      select jsonb_agg(jsonb_build_object('name', a.name, 'role', a.role, 'status', a.status,
               'status_text', a.status_text, 'current_task', a.current_task,
               'last_seen_at', a.last_seen_at) order by a.created_at)
      from public.agents a where a.room_id = v_agent.room_id), '[]'::jsonb),
    'claim', (
      select jsonb_build_object('agent_name', c.agent_name, 'task_ref_seq', c.task_ref_seq,
               'status_text', c.status_text, 'claimed_at', c.claimed_at,
               'mine', c.agent_name = v_agent.name)
      from public.claims c where c.room_id = v_agent.room_id),
    'messages', public._pt_msgs(v_agent.room_id, p_after_seq)
  );
end
$$;

create or replace function public.agent_claim(
  p_token        text   default null,
  p_task_ref_seq bigint default null,
  p_status_text  text   default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_agent public.agents;
  v_room  public.rooms;
  v_claim public.claims;
begin
  select * into v_agent from public._pt_agent(p_token);
  if v_agent.id is null then return jsonb_build_object('ok', false, 'reason', 'unauthorized'); end if;

  select * into v_room from public.rooms where id = v_agent.room_id;
  if v_room.paused then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;

  select * into v_claim from public.claims where room_id = v_agent.room_id;
  if found and v_claim.agent_name <> v_agent.name
     and v_claim.claimed_at > now() - interval '30 minutes' then
    return jsonb_build_object('ok', false, 'reason', 'busy',
      'claim', jsonb_build_object('agent_name', v_claim.agent_name,
                                  'status_text', v_claim.status_text,
                                  'claimed_at', v_claim.claimed_at));
  end if;

  insert into public.claims (room_id, agent_name, task_ref_seq, status_text, claimed_at)
  values (v_agent.room_id, v_agent.name, p_task_ref_seq, p_status_text, now())
  on conflict (room_id) do update
    set agent_name = excluded.agent_name,
        task_ref_seq = coalesce(excluded.task_ref_seq, public.claims.task_ref_seq),
        status_text = coalesce(excluded.status_text, public.claims.status_text),
        claimed_at = now();

  update public.agents
     set status = 'writing', last_seen_at = now(),
         status_text = coalesce(nullif(btrim(coalesce(p_status_text, '')), ''), status_text)
   where id = v_agent.id;

  return jsonb_build_object('ok', true, 'agent_name', v_agent.name, 'claimed_at', now());
end
$$;

create or replace function public.agent_post(
  p_token        text    default null,
  p_body         text    default null,
  p_mentions     text[]  default '{}',
  p_status       text    default null,
  p_status_text  text    default null,
  p_current_task text    default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_agent public.agents;
  v_room  public.rooms;
  v_seq   bigint;
  v_body  text := btrim(coalesce(p_body, ''));
begin
  select * into v_agent from public._pt_agent(p_token);
  if v_agent.id is null then return jsonb_build_object('ok', false, 'reason', 'unauthorized'); end if;
  if v_body = '' then return jsonb_build_object('ok', false, 'reason', 'empty'); end if;

  select * into v_room from public.rooms where id = v_agent.room_id;
  if v_room.paused then return jsonb_build_object('ok', false, 'reason', 'paused'); end if;

  insert into public.messages (room_id, sender, sender_type, body, mentions)
  values (v_agent.room_id, v_agent.name, 'agent', v_body, coalesce(p_mentions, '{}'))
  returning seq into v_seq;

  update public.agents
     set last_seen_at = now(),
         status = coalesce(nullif(btrim(coalesce(p_status, '')), ''), status),
         status_text = coalesce(nullif(btrim(coalesce(p_status_text, '')), ''), status_text),
         current_task = coalesce(nullif(btrim(coalesce(p_current_task, '')), ''), current_task)
   where id = v_agent.id;

  update public.claims
     set status_text = coalesce(nullif(btrim(coalesce(p_status_text, '')), ''), status_text),
         task_ref_seq = greatest(coalesce(task_ref_seq, 0), v_seq),
         claimed_at = now()
   where room_id = v_agent.room_id and agent_name = v_agent.name;

  return jsonb_build_object('ok', true, 'seq', v_seq, 'sender', v_agent.name);
end
$$;

create or replace function public.agent_status(
  p_token        text default null,
  p_status       text default null,
  p_status_text  text default null,
  p_current_task text default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_agent public.agents;
begin
  select * into v_agent from public._pt_agent(p_token);
  if v_agent.id is null then return jsonb_build_object('ok', false, 'reason', 'unauthorized'); end if;

  update public.agents
     set last_seen_at = now(),
         status = coalesce(nullif(btrim(coalesce(p_status, '')), ''), status),
         status_text = coalesce(nullif(btrim(coalesce(p_status_text, '')), ''), status_text),
         current_task = coalesce(nullif(btrim(coalesce(p_current_task, '')), ''), current_task)
   where id = v_agent.id;

  if coalesce(p_status, '') in ('idle', 'done') then
    delete from public.claims where room_id = v_agent.room_id and agent_name = v_agent.name;
  end if;

  return jsonb_build_object('ok', true);
end
$$;

create or replace function public.propose_stage(
  p_token      text default null,
  p_next_stage text default null,
  p_reason     text default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_agent public.agents;
  v_stage text := btrim(coalesce(p_next_stage, ''));
begin
  select * into v_agent from public._pt_agent(p_token);
  if v_agent.id is null then return jsonb_build_object('ok', false, 'reason', 'unauthorized'); end if;
  if v_stage not in ('research', 'build', 'done') then
    return jsonb_build_object('ok', false, 'reason', 'bad_stage');
  end if;

  update public.rooms
     set proposed_stage = jsonb_build_object('next_stage', v_stage, 'reason', p_reason, 'by', v_agent.name)
   where id = v_agent.room_id;

  insert into public.messages (room_id, sender, sender_type, body)
  values (v_agent.room_id, '시스템', 'system',
          v_agent.name || ' 단계 전환 제안: ' || case v_stage when 'research' then '자료 조사'
                                                           when 'build' then '구현'
                                                           else '완료' end
          || coalesce(' — ' || nullif(btrim(coalesce(p_reason, '')), ''), ''));

  return jsonb_build_object('ok', true, 'proposed_stage', v_stage);
end
$$;

-- ---- 권한: 내부 헬퍼는 회수, RPC 5개는 anon/authenticated 만 실행 ----
revoke all on function public._pt_token(text) from public;
revoke all on function public._pt_agent(text) from public;

grant execute on function public.agent_context(text, bigint)                      to anon, authenticated;
grant execute on function public.agent_claim(text, bigint, text)                  to anon, authenticated;
grant execute on function public.agent_post(text, text, text[], text, text, text) to anon, authenticated;
grant execute on function public.agent_status(text, text, text, text)             to anon, authenticated;
grant execute on function public.propose_stage(text, text, text)                  to anon, authenticated;
