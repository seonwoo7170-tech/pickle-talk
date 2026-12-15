-- =====================================================================
-- pickle-talk : 선우님 전용 멀티 AI 협업 톡
-- 모든 접근은 SECURITY DEFINER RPC 로만. 테이블 직접 접근은 RLS 로 봉인.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------- tables
create table if not exists public.rooms (
  id             text primary key,
  title          text not null,
  owner_key_hash text not null,
  passcode_hash  text,
  stage          text not null default 'research' check (stage in ('research','build','done')),
  proposed_stage jsonb,
  paused         boolean not null default false,
  created_at     timestamptz not null default now()
);

create table if not exists public.agents (
  id           uuid primary key default gen_random_uuid(),
  room_id      text not null references public.rooms(id) on delete cascade,
  name         text not null,
  role         text,
  token_hash   text not null,
  status       text not null default 'idle',
  status_text  text,
  current_task text,
  last_seen_at timestamptz,
  created_at   timestamptz not null default now()
);
create index if not exists agents_room_idx on public.agents(room_id);

create table if not exists public.messages (
  seq         bigserial primary key,
  room_id     text not null references public.rooms(id) on delete cascade,
  sender      text not null,
  sender_type text not null default 'user',
  body        text not null,
  mentions    text[] not null default '{}',
  created_at  timestamptz not null default now()
);
create index if not exists messages_room_seq_idx on public.messages(room_id, seq);

create table if not exists public.claims (
  room_id      text primary key references public.rooms(id) on delete cascade,
  agent_name   text not null,
  task_ref_seq bigint,
  status_text  text,
  claimed_at   timestamptz not null default now()
);

-- ------------------------------------------------------------------ RLS
alter table public.rooms    enable row level security;
alter table public.agents   enable row level security;
alter table public.messages enable row level security;
alter table public.claims   enable row level security;

revoke all on public.rooms, public.agents, public.messages, public.claims from anon, authenticated;
revoke all on sequence public.messages_seq_seq from anon, authenticated;
grant select, insert, update, delete on public.rooms, public.agents, public.messages, public.claims to service_role;
grant usage, select on sequence public.messages_seq_seq to service_role;

-- -------------------------------------------------------------- helpers
create or replace function public._pt_is_owner(p_room public.rooms, p_key text)
returns boolean
language sql immutable
as $$
  select p_key is not null and p_key <> ''
     and p_room.owner_key_hash = extensions.crypt(p_key, p_room.owner_key_hash)
$$;

create or replace function public._pt_msgs(p_room_id text, p_after_seq bigint)
returns jsonb
language sql security definer set search_path = public, extensions, pg_temp
as $$
  select coalesce(jsonb_agg(to_jsonb(m) order by m.seq), '[]'::jsonb)
  from (
    select seq, sender, sender_type, body, mentions, created_at
    from public.messages
    where room_id = p_room_id
      and (coalesce(p_after_seq, 0) <= 0 or seq > p_after_seq)
    order by seq desc
    limit case when coalesce(p_after_seq, 0) <= 0 then 120 else 500 end
  ) m
$$;

-- --------------------------------------------------------- 방 만들기 / 읽기
create or replace function public.create_room(p_title text, p_passcode text default null)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_id  text;
  v_key text;
begin
  loop
    v_id := regexp_replace(encode(extensions.gen_random_bytes(9), 'base64'), '[^a-zA-Z0-9]', '', 'g');
    exit when not exists (select 1 from public.rooms where id = v_id);
  end loop;

  v_key := encode(extensions.gen_random_bytes(24), 'hex');

  insert into public.rooms (id, title, owner_key_hash, passcode_hash)
  values (
    v_id,
    coalesce(nullif(btrim(p_title), ''), '새 작업방'),
    extensions.crypt(v_key, extensions.gen_salt('bf', 8)),
    case when p_passcode is null or btrim(p_passcode) = '' then null
         else extensions.crypt(p_passcode, extensions.gen_salt('bf', 8)) end
  );

  insert into public.messages (room_id, sender, sender_type, body)
  values (v_id, '시스템', 'system', '방이 만들어졌습니다. 위쪽 [AI 초대]에서 피클·뮤즈·클로드를 부르세요.');

  return jsonb_build_object('ok', true, 'room_id', v_id, 'owner_key', v_key);
end
$$;

create or replace function public.get_room_context(
  p_room_id   text,
  p_owner_key text   default null,
  p_passcode  text   default null,
  p_after_seq bigint default 0
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_room public.rooms;
  v_role text;
begin
  select * into v_room from public.rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'not_found');
  end if;

  if public._pt_is_owner(v_room, p_owner_key) then
    v_role := 'owner';
  elsif v_room.passcode_hash is not null then
    if p_passcode is not null and p_passcode <> ''
       and v_room.passcode_hash = extensions.crypt(p_passcode, v_room.passcode_hash) then
      v_role := 'guest';
    else
      return jsonb_build_object('ok', false, 'reason', 'need_passcode',
                                'has_passcode', true, 'title', v_room.title);
    end if;
  else
    v_role := 'guest';
  end if;

  return jsonb_build_object(
    'ok', true,
    'role', v_role,
    'room', jsonb_build_object(
      'id', v_room.id,
      'title', v_room.title,
      'stage', v_room.stage,
      'proposed_stage', v_room.proposed_stage,
      'paused', v_room.paused,
      'has_passcode', v_room.passcode_hash is not null,
      'created_at', v_room.created_at
    ),
    'agents', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'name', a.name, 'role', a.role, 'status', a.status,
               'status_text', a.status_text, 'current_task', a.current_task,
               'last_seen_at', a.last_seen_at) order by a.created_at)
      from public.agents a where a.room_id = p_room_id), '[]'::jsonb),
    'claim', (
      select jsonb_build_object('agent_name', c.agent_name, 'task_ref_seq', c.task_ref_seq,
               'status_text', c.status_text, 'claimed_at', c.claimed_at)
      from public.claims c where c.room_id = p_room_id),
    'messages', public._pt_msgs(p_room_id, p_after_seq)
  );
end
$$;

-- --------------------------------------------------- 방장: 글쓰기 / 관리
create or replace function public.post_user_message(
  p_room_id   text,
  p_owner_key text,
  p_body      text,
  p_mentions  text[] default '{}',
  p_passcode  text   default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_room public.rooms;
  v_seq  bigint;
  v_body text := btrim(coalesce(p_body, ''));
begin
  if v_body = '' then
    return jsonb_build_object('ok', false, 'reason', 'empty');
  end if;

  select * into v_room from public.rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'not_found');
  end if;

  if not (public._pt_is_owner(v_room, p_owner_key)
          or (v_room.passcode_hash is not null and p_passcode is not null
              and v_room.passcode_hash = extensions.crypt(p_passcode, v_room.passcode_hash))
          or (v_room.passcode_hash is null)) then
    return jsonb_build_object('ok', false, 'reason', 'unauthorized');
  end if;

  if v_room.paused then
    return jsonb_build_object('ok', false, 'reason', 'paused');
  end if;

  insert into public.messages (room_id, sender, sender_type, body, mentions)
  values (p_room_id, '방장', 'user', v_body, coalesce(p_mentions, '{}'))
  returning seq into v_seq;

  return jsonb_build_object('ok', true, 'seq', v_seq);
end
$$;

create or replace function public.invite_agent(
  p_room_id   text,
  p_owner_key text,
  p_name      text,
  p_role      text default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_room  public.rooms;
  v_name  text := nullif(btrim(coalesce(p_name, '')), '');
  v_token text;
  v_id    uuid;
begin
  select * into v_room from public.rooms where id = p_room_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not public._pt_is_owner(v_room, p_owner_key) then
    return jsonb_build_object('ok', false, 'reason', 'unauthorized');
  end if;
  if v_name is null then return jsonb_build_object('ok', false, 'reason', 'no_name'); end if;

  v_token := encode(extensions.gen_random_bytes(24), 'hex');

  insert into public.agents (room_id, name, role, token_hash)
  values (p_room_id, v_name, nullif(btrim(coalesce(p_role, '')), ''),
          extensions.crypt(v_token, extensions.gen_salt('bf', 8)))
  returning id into v_id;

  insert into public.messages (room_id, sender, sender_type, body)
  values (p_room_id, '시스템', 'system', v_name || ' 초대됨');

  return jsonb_build_object('ok', true, 'agent_id', v_id, 'name', v_name, 'token', v_token);
end
$$;

create or replace function public.remove_agent(
  p_room_id   text,
  p_owner_key text,
  p_agent_id  uuid
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_room public.rooms;
  v_name text;
begin
  select * into v_room from public.rooms where id = p_room_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not public._pt_is_owner(v_room, p_owner_key) then
    return jsonb_build_object('ok', false, 'reason', 'unauthorized');
  end if;

  delete from public.agents where id = p_agent_id and room_id = p_room_id returning name into v_name;
  if v_name is null then return jsonb_build_object('ok', false, 'reason', 'no_agent'); end if;

  delete from public.claims where room_id = p_room_id and agent_name = v_name;
  insert into public.messages (room_id, sender, sender_type, body)
  values (p_room_id, '시스템', 'system', v_name || ' 내보냄');

  return jsonb_build_object('ok', true);
end
$$;

create or replace function public.approve_stage(
  p_room_id   text,
  p_owner_key text,
  p_stage     text default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_room  public.rooms;
  v_stage text;
begin
  select * into v_room from public.rooms where id = p_room_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not public._pt_is_owner(v_room, p_owner_key) then
    return jsonb_build_object('ok', false, 'reason', 'unauthorized');
  end if;

  v_stage := coalesce(nullif(btrim(coalesce(p_stage, '')), ''),
                      v_room.proposed_stage->>'next_stage',
                      case v_room.stage when 'research' then 'build' when 'build' then 'done' else 'research' end);

  if v_stage not in ('research', 'build', 'done') then
    return jsonb_build_object('ok', false, 'reason', 'bad_stage');
  end if;

  update public.rooms set stage = v_stage, proposed_stage = null where id = p_room_id;
  delete from public.claims where room_id = p_room_id;

  insert into public.messages (room_id, sender, sender_type, body)
  values (p_room_id, '시스템', 'system',
          '단계 이동 → ' || case v_stage when 'research' then '자료 조사'
                                        when 'build' then '구현'
                                        else '완료' end);

  return jsonb_build_object('ok', true, 'stage', v_stage);
end
$$;

create or replace function public.toggle_pause(
  p_room_id   text,
  p_owner_key text,
  p_paused    boolean default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_room   public.rooms;
  v_paused boolean;
begin
  select * into v_room from public.rooms where id = p_room_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not public._pt_is_owner(v_room, p_owner_key) then
    return jsonb_build_object('ok', false, 'reason', 'unauthorized');
  end if;

  v_paused := coalesce(p_paused, not v_room.paused);
  update public.rooms set paused = v_paused where id = p_room_id;

  insert into public.messages (room_id, sender, sender_type, body)
  values (p_room_id, '시스템', 'system', case when v_paused then '일시정지 — AI는 쓰지 않고 대기합니다.'
                                              else '다시 시작 — AI가 이어서 작업할 수 있습니다.' end);

  return jsonb_build_object('ok', true, 'paused', v_paused);
end
$$;

create or replace function public.delete_room(p_room_id text, p_owner_key text)
returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare
  v_room public.rooms;
begin
  select * into v_room from public.rooms where id = p_room_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not public._pt_is_owner(v_room, p_owner_key) then
    return jsonb_build_object('ok', false, 'reason', 'unauthorized');
  end if;
  delete from public.rooms where id = p_room_id;
  return jsonb_build_object('ok', true);
end
$$;

-- ------------------------------------------------------------ 에이전트 API
-- 토큰 해석: 본문 p_token이 있으면 그것, 없으면(대개 NULL/빈 값) HTTP 헤더 X-Agent-Token.
-- check.sh 같은 자동 감시가 토큰을 본문 JSON에 적지 않고 헤더로만 넣을 수 있게 한다.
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

-- ---------------------------------------------------------------- grants
revoke all on function public._pt_is_owner(public.rooms, text)   from public;
revoke all on function public._pt_msgs(text, bigint)             from public;
revoke all on function public._pt_token(text) from public;
revoke all on function public._pt_agent(text)                    from public;

grant execute on function public.create_room(text, text)                                   to anon, authenticated;
grant execute on function public.get_room_context(text, text, text, bigint)                to anon, authenticated;
grant execute on function public.post_user_message(text, text, text, text[], text)         to anon, authenticated;
grant execute on function public.invite_agent(text, text, text, text)                      to anon, authenticated;
grant execute on function public.remove_agent(text, text, uuid)                            to anon, authenticated;
grant execute on function public.approve_stage(text, text, text)                           to anon, authenticated;
grant execute on function public.toggle_pause(text, text, boolean)                         to anon, authenticated;
grant execute on function public.delete_room(text, text)                                   to anon, authenticated;
grant execute on function public.agent_context(text, bigint)                               to anon, authenticated;
grant execute on function public.agent_claim(text, bigint, text)                           to anon, authenticated;
grant execute on function public.agent_post(text, text, text[], text, text, text)          to anon, authenticated;
grant execute on function public.agent_status(text, text, text, text)                      to anon, authenticated;
grant execute on function public.propose_stage(text, text, text)                           to anon, authenticated;

-- -------------------------------------------------------------- realtime
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
    alter publication supabase_realtime add table public.messages;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'agents') then
    alter publication supabase_realtime add table public.agents;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'rooms') then
    alter publication supabase_realtime add table public.rooms;
  end if;
end
$$;
