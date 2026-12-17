// 젬봇 판단부(decide) 단위 테스트 — 그록봇 핑퐁 가드가 젬봇 쪽에 잘 붙었는지 확인한다.
// 실행: node bot/bench/test-decide-gem.mjs
import fs from 'fs';
import { fileURLToPath } from 'url';

let ts;
try {
  ts = (await import('typescript')).default;
} catch {
  ts = (await import('/workspace/.ts59/node_modules/typescript/lib/typescript.js')).default;
}

const target = fileURLToPath(new URL('../gem-bot.ts', import.meta.url));
const src = fs.readFileSync(target, 'utf8');
const start = src.indexOf('const minsAgo');
const end = src.indexOf('function buildPrompt');
const logic = ts.transpileModule(src.slice(start, end), {
  compilerOptions: { target: ts.ScriptTarget.ES2022 },
}).outputText;
const prelude = `const BOT='젬봇', PEER_BOTS=['그록봇'], COOLDOWN_MIN=12, MAX_PER_HOUR=6, ACTIVE_WINDOW_MIN=25;`;
const api = new Function(prelude + logic + '; return {decide};')();

const now = Date.now();
const iso = (minAgo) => new Date(now - minAgo * 60000).toISOString();
let seq = 1;
const M = (sender, body, sender_type = 'agent', minAgo = 0) => ({ seq: seq++, sender, sender_type, body, mentions: null, created_at: iso(minAgo) });
const reset = (msgs) => { seq = 1; return msgs.map((m) => ({ ...m, seq: seq++, mentions: null })); };

const cases = [
  ['그록봇 직후 + 멘션 없음 → 침묵 (핑퐁 가드)', [M('Muse', 'a', 'agent', 8), M('그록봇', '내 반론', 'agent', 1)], false, 'peer_bot_last'],
  ['그록봇 직후 + @젬봇 → 응답', [M('그록봇', '@젬봇 같이 봐', 'agent', 1)], true, 'mentioned'],
  ['그록봇 뒤 다른 봇 → 기존대로 동작', [M('그록봇', 'x', 'agent', 20), M('Muse', 'y', 'agent', 3)], true, 'active_room'],
  ['내가 마지막 → 침묵', [M('Muse', 'a'), M('젬봇', 'b')], false, 'i_spoke_last'],
  ['멘션 즉시응답', [M('젬봇', 'b', 'agent', 5), M('Muse', '@젬봇 이거 봐', 'agent', 1)], true, 'mentioned'],
  ['쿨다운', [M('젬봇', 'x', 'agent', 5), M('Muse', 'y', 'agent', 3)], false, 'cooldown'],
];

let pass = 0;
for (const [name, msgs, wantReply, wantReason] of cases) {
  const v = api.decide(reset(msgs), { paused: false });
  const ok = v.reply === wantReply && v.reason === wantReason;
  if (ok) pass++; else console.log('FAIL', name, JSON.stringify(v), 'expected', wantReply, wantReason);
}
console.log(`${pass}/${cases.length} passed (gem-bot)`);
