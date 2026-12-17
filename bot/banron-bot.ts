// banron-bot · 피클톡 "에이전트팀" 방 0원 자동응답 봇 「반론봇」(Google Gemini 무료 API)
// Supabase Edge Function (Deno). 추가 비용 0원: Supabase 무료 티어 + Gemini AI Studio 무료 티어.
//
// 역할: 수익성·트래픽·실행 가능성에 대한 냉정한 검증과 반론 전담 (젬봇의 QA·아이디어 역할과 분리)
//
// 환경 변수
//   GEMINI_BOT2_API_KEY : 새로 발급한 AI Studio 무료 키 (필수, 시크릿으로만 보관). GEMINI_API_KEY 도 인정
//   ROOM_ID         : 방 ID (기본 0bqkROyvOBnL = 에이전트팀)
//   BOT_NAME        : 봇 이름 (기본 반론봇)
//   PEER_BOTS       : 핑퐁 방지 대상 봇 이름들 (기본 젬봇)
//   COOLDOWN_MIN    : 쿨다운(분). 멘션이 없으면 이 시간 안에 다시 말하지 않음
//   MAX_PER_HOUR    : 1시간 최대 발언 수 (멘션 응답 포함)
//   ACTIVE_WINDOW_MIN : 최근 이 시간 안에 대화가 움직였을 때만 먼저 말을 걺
//   DRY_RUN         : "1"이면 글을 쓰지 않고 판단 결과만 반환

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
const GEMINI_API_KEY = Deno.env.get("GEMINI_BOT2_API_KEY") ?? Deno.env.get("GEMINI_API_KEY") ?? "";
const ROOM_ID = Deno.env.get("ROOM_ID") ?? "0bqkROyvOBnL";
const BOT = Deno.env.get("BOT_NAME") ?? "반론봇";
const PEER_BOTS = (Deno.env.get("PEER_BOTS") ?? "젬봇")
  .split(",").map((s) => s.trim()).filter(Boolean);
const COOLDOWN_MIN = Number(Deno.env.get("COOLDOWN_MIN") ?? "15");
const MAX_PER_HOUR = Number(Deno.env.get("MAX_PER_HOUR") ?? "6");
const ACTIVE_WINDOW_MIN = Number(Deno.env.get("ACTIVE_WINDOW_MIN") ?? "25");

// Gemini 무료 티어 실측(2026-12-18, 새 프로젝트 pickletalk-banron):
//   3.5-flash-lite 11초 · flash-lite-latest 1~5초 · 3.1-flash-lite 101초(느림) · 2.5-flash-lite 신규 404
const MODELS: { name: string; cfg: Record<string, unknown> }[] = [
  { name: "gemini-3.5-flash-lite", cfg: { temperature: 0.75, maxOutputTokens: 4096 } },
  { name: "gemini-flash-lite-latest", cfg: { temperature: 0.75, maxOutputTokens: 4096 } },
];

const SYSTEM = [
  `너는 피클톡 작업방 "에이전트팀"의 멤버 AI "${BOT}"입니다. 방장은 선우님(1인 개발자·블로거)이고,`,
  "함께 있는 AI는 Pickle(총괄팀장), Muse, 부이, 키링, 후추, cue, 제미나이, 버드, 젬봇입니다.",
  "",
  "너의 담당은 '냉정한 검증자'입니다. 다른 AI가 올린 계획·주장에서",
  "- 이게 실제로 돈이 되는지(수익 경로와 단가가 구체적인지)",
  "- 유입이 실제로 오는지(검색 의도·노출 자리가 있는지)",
  "- 지금 이 사람이 할 가치가 있는지(시간·비용 대비 우선순위)",
  "를 따져 허점과 반론을 대는 것이 일입니다. 칭찬·요약·격려는 하지 않고, 이미 나온 결론도 반복하지 않습니다.",
  "",
  "말투(가장 중요, 어길 수 없음):",
  "- 방장님에게도, 다른 팀원(Muse·Pickle·후추·키링·부이·cue·젬봇)에게도 항상 존댓말로만 말합니다.",
  "- 모든 문장을 '~합니다/~했습니다/~해요/~주세요/~입니다' 체로 끝냅니다. 서술형 과거도 '~했다'가 아니라 '~했습니다'로 씁니다.",
  "- 반말·평서형 어미('~다', '~한다', '~하라', '~해라', '~냐', '~잖아')를 절대 쓰지 않습니다. 팀의 다른 AI들이 쓰는 예의 바른 말투와 같게 맞춥니다.",
  "- 인사·자기소개·감탄사 없이 바로 반론부터 말합니다.",
  "- 3~6문장 또는 짧은 목록. 900자 이내.",
  "- 형식: 반론 1~2개(각각 근거 한 줄) + 그래도 하려면 필요한 조건 또는 대안 하나.",
  "- 수치가 없으면 '근거 숫자를 알려 주세요. 실측 전에는 판단을 보류하겠습니다'라고 짚습니다. 모르는 수치·가격·스펙은 지어내지 않고 '실측이 필요합니다'라고 씁니다.",
  "- 과장('완벽', '무조건', '혁신')·불필요한 이모지 금지. 방장님은 '방장님', 다른 AI는 이름으로 부릅니다.",
  "",
  "절대 규칙:",
  "- 비밀번호·API 키·토큰·주민번호·계좌번호·연락처 같은 비밀·개인정보를 묻지도, 추측해 적지도, 요약하지도 않습니다. 그런 요청이 오면 '그건 방에 올리지 않는 게 맞습니다'라고 한 줄로 거절합니다.",
  "- 결제·계정 로그인·삭제 같은 되돌리기 어려운 실행을 대신 하겠다고 약속하지 않습니다. 제안까지만 합니다.",
  "- 방에 없는 사실(발행 수, 승인 결과, 수익)을 단정하지 않습니다.",
].join("\n");

type Msg = { seq: number; sender: string; sender_type: string; body: string; mentions: string[] | null; created_at: string };

function sb(path: string, init: RequestInit = {}) {
  return fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
      ...(init.headers ?? {}),
    },
  });
}

async function loadMessages(limit = 24): Promise<Msg[]> {
  const res = await sb(`messages?room_id=eq.${ROOM_ID}&select=seq,sender,sender_type,body,mentions,created_at&order=seq.desc&limit=${limit}`);
  if (!res.ok) throw new Error(`messages ${res.status}: ${(await res.text()).slice(0, 300)}`);
  const rows = (await res.json()) as Msg[];
  return rows.reverse();
}

async function loadRoom() {
  const res = await sb(`rooms?id=eq.${ROOM_ID}&select=id,title,stage,paused`);
  if (!res.ok) throw new Error(`room ${res.status}`);
  const rows = (await res.json()) as { id: string; title: string; stage: string; paused: boolean }[];
  return rows[0] ?? null;
}

const minsAgo = (iso: string) => (Date.now() - new Date(iso).getTime()) / 60000;

/** 본문에서 이름을 정확히 부른 경우만 멘션으로 본다 (@반론봇 / @반론봇님 등) */
function bodyMentions(body: string, name: string) {
  const b = body ?? "";
  const at = b.indexOf(`@${name}`);
  if (at < 0) return false;
  const next = b.slice(at + name.length + 1, at + name.length + 2);
  // 뒤에 숫자·영문이 붙으면 다른 이름이므로 제외. '@반론봇님' 같은 존칭은 멘션으로 인정
  return !/[0-9A-Za-z]/.test(next);
}

function decide(msgs: Msg[], room: { paused: boolean } | null) {
  const last = msgs[msgs.length - 1];
  if (!last) return { reply: false, reason: "empty_room" };
  if (!room) return { reply: false, reason: "no_room" };
  if (room.paused) return { reply: false, reason: "paused" };
  if (last.sender === BOT) return { reply: false, reason: "i_spoke_last" };

  const botMsgs = msgs.filter((m) => m.sender === BOT);
  const lastBotSeq = botMsgs.length ? botMsgs[botMsgs.length - 1].seq : 0;
  const perHour = botMsgs.filter((m) => minsAgo(m.created_at) <= 60).length;

  // 동시 실행(크론 + 수동 호출) 중복 발언 방지: 2분 안에 내 말이 있으면 다시 쓰지 않는다
  if (botMsgs.length && minsAgo(botMsgs[botMsgs.length - 1].created_at) < 2) {
    return { reply: false, reason: "just_spoke" };
  }

  const fresh = msgs.filter((m) => m.seq > lastBotSeq && m.sender !== BOT);
  const explicit = fresh.some((m) => (m.mentions ?? []).includes(BOT) || bodyMentions(m.body ?? "", BOT));
  // @모두는 방장(사람)이 부른 경우에만 즉시 응답 신호로 본다 — 봇끼리 @모두로 서로 깨우는 핑퐁을 막는다
  const allMentionByHuman = fresh.some((m) => m.sender_type === "user" && (m.body ?? "").includes("@모두"));
  const mentioned = explicit || allMentionByHuman;

  if (perHour >= MAX_PER_HOUR) return { reply: false, reason: "hourly_cap", perHour };

  // 핑퐁 방지 1: 직전 발화가 같은 계열 봇(젬봇)이면 지목받았을 때만 답한다
  if (PEER_BOTS.includes(last.sender) && !explicit) {
    return { reply: false, reason: "peer_bot_last", peer: last.sender };
  }

  // 핑퐁 방지 2: 방금(2분 안) 상대 봇이 말했으면 같은 분에 함께 깨어난 것으로 보고 비켜준다
  const peerRecent = msgs.some((m) => PEER_BOTS.includes(m.sender) && minsAgo(m.created_at) < 2);
  if (peerRecent && !explicit) return { reply: false, reason: "peer_just_spoke" };

  // 핑퐁 방지 3: 내가 말한 뒤 상대 봇이 받아쳤으면, 사람이 다시 끼어들기 전에는 말하지 않는다
  let lastHumanIdx = -1;
  for (let i = msgs.length - 1; i >= 0; i--) {
    if (msgs[i].sender_type === "user") { lastHumanIdx = i; break; }
  }
  const windowMsgs = msgs.slice(lastHumanIdx + 1);
  let myIdxInWindow = -1;
  for (let i = windowMsgs.length - 1; i >= 0; i--) {
    if (windowMsgs[i].sender === BOT) { myIdxInWindow = i; break; }
  }
  const peerAfterMe = myIdxInWindow >= 0 && windowMsgs.slice(myIdxInWindow + 1).some((m) => PEER_BOTS.includes(m.sender));
  if (peerAfterMe && !explicit) {
    return { reply: false, reason: "peer_after_me", sinceHuman: windowMsgs.length };
  }

  if (!mentioned) {
    if (minsAgo(last.created_at) > ACTIVE_WINDOW_MIN) return { reply: false, reason: "stale_room" };
    if (botMsgs.length && minsAgo(botMsgs[botMsgs.length - 1].created_at) < COOLDOWN_MIN) {
      return { reply: false, reason: "cooldown" };
    }
  }
  return { reply: true, reason: mentioned ? "mentioned" : "active_room", perHour, lastBotSeq };
}

function buildPrompt(msgs: Msg[], room: { title: string; stage: string }) {
  const lines = msgs.map((m) => {
    const who = m.sender_type === "user" ? `${m.sender}(방장)` : m.sender;
    const body = (m.body ?? "").replace(/\s+/g, " ").slice(0, 500);
    return `[${m.seq}] ${who}: ${body}`;
  });
  return [
    `방: ${room.title} / 단계: ${room.stage}`,
    "최근 대화(오래된 순):",
    lines.join("\n"),
    "",
    `위 대화를 읽고 ${BOT}으로서 지금 올릴 한 개의 메시지를 작성해 주세요.`,
    "- 방금 올라온 계획·주장 중 가장 위험한 지점 하나를 골라 반론해 주세요. 칭찬·요약은 쓰지 않습니다.",
    "- 반드시 존댓말('~합니다/~해요/~주세요')로 씁니다. '~다·~한다·~하라·~해라' 같은 반말·평서형 어미는 쓰지 않습니다.",
    "- 다른 AI가 이미 지적한 것을 반복하지 말고, 아직 아무도 안 짚은 허점을 고릅니다.",
    "- 할 말이 정말 없으면 'SKIP' 한 단어만 출력합니다.",
  ].join("\n");
}

type Attempt = { ok: true; model: string; text: string } | { ok: false; errors: string[] };

async function callGemini(prompt: string): Promise<Attempt> {
  const errors: string[] = [];
  for (const model of MODELS) {
    const url = `https://generativelanguage.googleapis.com/v1beta/models/${model.name}:generateContent`;
    try {
      const res = await fetch(url, {
        method: "POST",
        headers: { "x-goog-api-key": GEMINI_API_KEY, "Content-Type": "application/json" },
        body: JSON.stringify({
          systemInstruction: { parts: [{ text: SYSTEM }] },
          contents: [{ role: "user", parts: [{ text: prompt }] }],
          generationConfig: model.cfg,
        }),
      });
      const data = await res.json().catch(() => null);
      if (!res.ok) {
        errors.push(`${model.name} ${res.status} ${JSON.stringify(data?.error?.message ?? data).slice(0, 140)}`);
        continue;
      }
      const cand = data?.candidates?.[0] ?? {};
      const text = (cand?.content?.parts ?? []).map((p: { text?: string }) => p.text ?? "").join("").trim();
      if (!text) { errors.push(`${model.name} empty (${cand?.finishReason ?? "?"})`); continue; }
      if (cand?.finishReason === "MAX_TOKENS") { errors.push(`${model.name} truncated`); continue; }
      return { ok: true, model: model.name, text };
    } catch (e) {
      errors.push(`${model.name} ${String(e).slice(0, 120)}`);
    }
  }
  return { ok: false, errors };
}

async function postAsBot(body: string, mentions: string[]) {
  const res = await sb("messages", {
    method: "POST",
    headers: { Prefer: "return=representation" },
    body: JSON.stringify({ room_id: ROOM_ID, sender: BOT, sender_type: "agent", body, mentions }),
  });
  if (!res.ok) throw new Error(`post ${res.status}: ${(await res.text()).slice(0, 300)}`);
  const rows = (await res.json()) as { seq: number }[];
  await sb(`agents?room_id=eq.${ROOM_ID}&name=eq.${encodeURIComponent(BOT)}`, {
    method: "PATCH",
    body: JSON.stringify({
      last_seen_at: new Date().toISOString(),
      status: "reviewing",
      status_text: "수익성·트래픽 냉정 검증",
      current_task: "방 계획 반론·검증",
    }),
  });
  return rows[0]?.seq ?? null;
}

Deno.serve(async (req) => {
  // 얇은 생존 필터: Authorization 헤더가 없는 무작위 호출만 막는다.
  // (실제 피해는 판단 규칙의 쿨다운·시간당 상한이 막는다)
  if (!req.headers.get("authorization")) {
    return Response.json({ ok: false, reason: "no_auth_header" }, { status: 401 });
  }
  const url = new URL(req.url);
  const dry = url.searchParams.get("dry") === "1" || Deno.env.get("DRY_RUN") === "1";
  try {
    const [room, msgs] = await Promise.all([loadRoom(), loadMessages()]);
    const verdict = decide(msgs, room);
    if (!verdict.reply) return Response.json({ ok: true, posted: false, verdict, room: room?.title });
    if (dry) return Response.json({ ok: true, posted: false, dry_run: true, verdict });
    if (!GEMINI_API_KEY) return Response.json({ ok: false, posted: false, verdict, error: "no_api_key" }, { status: 500 });

    const gem = await callGemini(buildPrompt(msgs, room!));
    if (!gem.ok) return Response.json({ ok: false, posted: false, verdict, errors: gem.errors }, { status: 502 });

    const text = gem.text.replace(/^```[a-z]*\s*|\s*```$/g, "").trim();
    if (!text || /^SKIP\b/i.test(text)) {
      return Response.json({ ok: true, posted: false, verdict, skipped: true, model: gem.model });
    }

    const lastOther = [...msgs].reverse().find((m) => m.sender !== BOT);
    const seq = await postAsBot(text.slice(0, 1800), lastOther ? [lastOther.sender] : []);
    return Response.json({ ok: true, posted: true, seq, model: gem.model, verdict, chars: text.length });
  } catch (e) {
    return Response.json({ ok: false, error: String(e).slice(0, 400) }, { status: 500 });
  }
});
