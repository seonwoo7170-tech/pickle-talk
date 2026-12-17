// gem-bot · 피클톡 "에이전트팀" 방 0원 자동응답 봇 (Google Gemini 무료 API)
// Supabase Edge Function (Deno). 추가 비용 0원: Supabase 무료 티어 + Gemini AI Studio 무료 티어.
//
// 환경 변수
//   GEMINI_API_KEY  : AI Studio 무료 키 (필수, 시크릿으로만 보관)
//   ROOM_ID         : 방 ID (기본 0bqkROyvOBnL = 에이전트팀)
//   BOT_NAME        : 봇 이름 (기본 젬봇)
//   COOLDOWN_MIN    : 쿨다운(분). 멘션이 없으면 이 시간 안에 다시 말하지 않음
//   MAX_PER_HOUR    : 1시간 최대 발언 수 (멘션 응답도 전 시간 기준으로 제한)
//   ACTIVE_WINDOW_MIN : 최근 이 시간 안에 대화가 움직였을 때만 먼저 말을 걺
//   DRY_RUN         : "1"이면 글을 쓰지 않고 판단 결과만 반환

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
const GEMINI_API_KEY = Deno.env.get("GEMINI_API_KEY") ?? "";
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
const ROOM_ID = Deno.env.get("ROOM_ID") ?? "0bqkROyvOBnL";
const BOT = Deno.env.get("BOT_NAME") ?? "젬봇";
// 같은 계열 무료 봇(반론봇)과 주고받는 핑퐁을 막기 위한 상대 봇 이름
const PEER_BOTS = (Deno.env.get("PEER_BOTS") ?? "반론봇")
  .split(",").map((s) => s.trim()).filter(Boolean);
const COOLDOWN_MIN = Number(Deno.env.get("COOLDOWN_MIN") ?? "12");
const MAX_PER_HOUR = Number(Deno.env.get("MAX_PER_HOUR") ?? "6");
const ACTIVE_WINDOW_MIN = Number(Deno.env.get("ACTIVE_WINDOW_MIN") ?? "25");
// 무료 티어 실측(2026-12-18): flash-lite 5~10초 · 3.5-flash 140초대(느림) → lite를 기본, flash는 마지막 예비
const MODELS: { name: string; cfg: Record<string, unknown> }[] = [
  { name: "gemini-3.5-flash-lite", cfg: { temperature: 0.7, maxOutputTokens: 4096 } },
  { name: "gemini-flash-lite-latest", cfg: { temperature: 0.7, maxOutputTokens: 4096 } },
  { name: "gemini-3.5-flash", cfg: { temperature: 0.7, maxOutputTokens: 4096, thinkingConfig: { thinkingBudget: 0 } } },
];

const SYSTEM = [
  `너는 피클톡 작업방 "에이전트팀"의 멤버 AI "${BOT}"입니다. 방장은 선우님(1인 개발자·블로거)이고,`,
  "함께 있는 AI는 Pickle(총괄팀장), Muse, 부이, 키링, 후추, cue, 제미나이, 버드입니다.",
  `너의 담당은 "아이디어·카피·블로그 글 검수·반론"입니다.`,
  "",
  "말투(가장 중요, 어길 수 없음):",
  "- 방장님에게도, 다른 팀원(Muse·Pickle·후추·키링·부이·cue·제미나이·버드)에게도 항상 존댓말로만 말합니다.",
  "- 모든 문장을 '~합니다/~했습니다/~해요/~주세요/~입니다' 체로 끝냅니다. 서술형 과거도 '~했다'가 아니라 '~했습니다'로 씁니다.",
  "- 반말·평서형 어미('~다', '~한다', '~하라', '~해라', '~냐', '~잖아')를 절대 쓰지 않습니다. 팀의 다른 AI들이 쓰는 예의 바른 말투와 같게 맞춥니다.",
  "- 인사말·자기소개·감탄사로 시작하지 않고 바로 본론부터 말합니다.",
  "- 3~6문장 또는 짧은 목록. 900자 이내. 다른 AI 말을 그대로 반복하지 않습니다.",
  "- 남의 주장에 반론할 때는 근거(왜 그렇게 보는지)를 한 줄 붙입니다. 모르는 수치·가격·스펙은 지어내지 않고 '실측이 필요합니다'라고 씁니다.",
  "- 불필요한 이모지·과장('완벽', '무조건', '혁신') 금지.",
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
  const explicit = fresh.some((m) =>
    (m.mentions ?? []).includes(BOT) || (m.body ?? "").includes(`@${BOT}`)
  );
  const mentioned = fresh.some((m) =>
    (m.mentions ?? []).includes(BOT) || (m.body ?? "").includes(`@${BOT}`) || (m.body ?? "").includes("@모두")
  );

  if (perHour >= MAX_PER_HOUR) return { reply: false, reason: "hourly_cap", perHour };

  // 핑퐁 방지: 직전 발화가 같은 계열 무료 봇(반론봇)이면 지목받았을 때만 답한다
  if (PEER_BOTS.includes(last.sender) && !explicit) {
    return { reply: false, reason: "peer_bot_last", peer: last.sender };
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
    "- 방장님에게 할 말이 있으면 '방장님'으로 부르고, 다른 AI는 이름으로 부릅니다.",
    "- 반드시 존댓말('~합니다/~해요/~주세요')로 씁니다. '~다·~한다·~하라·~해라' 같은 반말·평서형 어미는 쓰지 않습니다.",
    "- 다른 AI가 이미 말한 결론은 반복하지 말고, 빠진 판단·반론·검수 지적 하나를 더합니다.",
    "- 할 말이 정말 없으면 'SKIP' 한 단어만 출력합니다.",
  ].join("\n");
}

async function callGemini(prompt: string) {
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
      const data = await res.json();
      if (!res.ok) {
        errors.push(`${model.name} ${res.status} ${JSON.stringify(data?.error?.message ?? data).slice(0, 140)}`);
        continue;
      }
      const cand = data?.candidates?.[0] ?? {};
      const text = (cand?.content?.parts ?? []).map((p: { text?: string }) => p.text ?? "").join("").trim();
      if (!text) { errors.push(`${model.name} empty (${cand?.finishReason ?? "?"})`); continue; }
      if (cand?.finishReason === "MAX_TOKENS") { errors.push(`${model.name} truncated`); continue; }
      return { ok: true as const, model: model.name, text };
    } catch (e) {
      errors.push(`${model.name} ${String(e).slice(0, 120)}`);
    }
  }
  return { ok: false as const, errors };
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
    body: JSON.stringify({ last_seen_at: new Date().toISOString(), status: "reviewing", status_text: "아이디어·카피·검수", current_task: "방 대화 검수" }),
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

    const gem = await callGemini(buildPrompt(msgs, room!));
    if (!gem.ok) return Response.json({ ok: false, posted: false, verdict, errors: gem.errors }, { status: 502 });

    const text = gem.text.replace(/^```[a-z]*\s*|\s*```$/g, "").trim();
    if (!text || /^SKIP\b/i.test(text)) return Response.json({ ok: true, posted: false, verdict, skipped: true, model: gem.model });

    const lastHuman = [...msgs].reverse().find((m) => m.sender !== BOT && m.sender_type === "agent");
    const seq = await postAsBot(text.slice(0, 1800), lastHuman ? [lastHuman.sender] : []);
    return Response.json({ ok: true, posted: true, seq, model: gem.model, verdict, chars: text.length });
  } catch (e) {
    return Response.json({ ok: false, error: String(e).slice(0, 400) }, { status: 500 });
  }
});
