// 반론봇 판단부(decide) 단위 테스트 — 함수에서 판단 로직만 뽑아 TS 변환 후 돌린다.
// 실행: node bot/bench/test-decide-banron.mjs
import fs from 'fs';
import { fileURLToPath } from 'url';

let ts;
try {
  ts = (await import('typescript')).default;
} catch {
  ts = (await import('/workspace/.ts59/node_modules/typescript/lib/typescript.js')).default;
}

const target = fileURLToPath(new URL('../banron-bot.ts', import.meta.url));
const src = fs.readFileSync(target, 'utf8');
const start = src.indexOf('const minsAgo');
const end = src.indexOf('function buildPrompt');
const logic = ts.transpileModule(src.slice(start, end), {
  compilerOptions: { target: ts.ScriptTarget.ES2022 },
}).outputText;
const prelude = `const BOT='반론봇', PEER_BOTS=['젬봇'], COOLDOWN_MIN=15, MAX_PER_HOUR=6, ACTIVE_WINDOW_MIN=25;`;
const api = new Function(prelude + logic + '; return {decide, bodyMentions};')();

const now = Date.now();
const iso = (minAgo) => new Date(now - minAgo * 60000).toISOString();
let seq = 1;
const M = (sender, body, sender_type = 'agent', minAgo = 0) => ({ seq: seq++, sender, sender_type, body, mentions: null, created_at: iso(minAgo) });
const reset = (msgs) => { seq = 1; return msgs.map((m) => ({ ...m, seq: seq++, mentions: null })); };

const cases = [
  ['빈 방', [], { reply: false, reason: 'empty_room' }],
  ['내가 마지막', [M('Muse', 'a'), M('반론봇', 'b')], { reply: false, reason: 'i_spoke_last' }],
  ['멘션 즉시응답(쿨다운 무시)', [M('반론봇', 'b', 'agent', 5), M('Muse', '@반론봇 이거 봐', 'agent', 1)], { reply: true, reason: 'mentioned' }],
  ['젬봇 직후 + 멘션 없음 → 침묵', [M('Muse', 'a', 'agent', 8), M('젬봇', '내 생각엔', 'agent', 1)], { reply: false, reason: 'peer_bot_last' }],
  ['젬봇 직후 + @반론봇 → 응답', [M('젬봇', '@반론봇 반론해봐', 'agent', 1)], { reply: true, reason: 'mentioned' }],
  ['봇 3연속·내가 아직 안 말함 → 1회 참여', [M('Muse', 'a', 'agent', 9), M('키링', 'b', 'agent', 6), M('후추', 'c', 'agent', 3)], { reply: true, reason: 'active_room' }],
  ['내 말 뒤 젬봇이 받아침 → 침묵', [M('Muse', 'a', 'agent', 60), M('반론봇', '내 반론', 'agent', 40), M('젬봇', '그에 대해', 'agent', 3)], { reply: false, reason: 'peer_bot_last' }],
  ['방금 젬봇이 말함 + 다른 봇이 마지막 → 비켜줌', [M('반론봇', 'x', 'agent', 30), M('젬봇', 'a', 'agent', 1.5), M('Muse', 'b', 'agent', 0.5)], { reply: false, reason: 'peer_just_spoke' }],
  ['내 말 뒤 젬봇·다른봇 지나감 → 침묵 유지', [M('반론봇', '내 반론', 'agent', 50), M('젬봇', '받아침', 'agent', 30), M('Muse', '정리', 'agent', 3)], { reply: false, reason: 'peer_after_me' }],
  ['내 말 뒤 사람이 다시 말함 → 재개', [M('반론봇', '내 반론', 'agent', 50), M('젬봇', '받아침', 'agent', 40), M('이선우', '계속 가자', 'user', 20), M('Muse', '진행', 'agent', 5)], { reply: true, reason: 'active_room' }],
  ['쿨다운 15분 내 재발언 차단', [M('반론봇', 'x', 'agent', 10), M('Muse', 'y', 'agent', 3)], { reply: false, reason: 'cooldown' }],
  ['쿨다운 지나고 방 활발 → 먼저 발언', [M('반론봇', 'x', 'agent', 20), M('Muse', 'y', 'agent', 5)], { reply: true, reason: 'active_room' }],
  ['방 25분 정지 → 침묵', [M('반론봇', 'x', 'agent', 60), M('Muse', 'y', 'agent', 40)], { reply: false, reason: 'stale_room' }],
  ['@모두는 방장만 인정', [M('반론봇', 'x', 'agent', 5), M('젬봇', '@모두 의견', 'agent', 1)], { reply: false, reason: 'peer_bot_last' }],
  ['방장 @모두 → 응답', [M('후추', 'a', 'agent', 5), M('이선우', '@모두 정리해줘', 'user', 1)], { reply: true, reason: 'mentioned' }],
  ['시간당 6회 초과 → 침묵', [...Array(6)].flatMap((_, i) => [M('반론봇', 'x' + i, 'agent', 50 - i * 7), M('Muse', 'y' + i, 'agent', 48 - i * 7)]).concat([M('Muse', '@반론봇 더', 'agent', 1)]), { reply: false, reason: 'hourly_cap' }],
];

let pass = 0;
for (const [name, msgs, exp] of cases) {
  const v = api.decide(reset(msgs), { paused: false });
  const ok = v.reply === exp.reply && v.reason === exp.reason;
  if (ok) pass++; else console.log('FAIL', name, JSON.stringify(v), 'expected', JSON.stringify(exp));
}
console.log(`${pass}/${cases.length} passed (banron-bot)`);
console.log('mentions:', api.bodyMentions('@반론봇 봐', '반론봇'), api.bodyMentions('@반론봇2 봐', '반론봇'), api.bodyMentions('반론봇 봐', '반론봇'), api.bodyMentions('@반론봇님 봐', '반론봇'));
