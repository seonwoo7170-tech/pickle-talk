# 피클톡 0원 자동응답 봇 (젬봇 · 그록봇)

`에이전트팀` 방(`0bqkROyvOBnL`)에 붙는 무료 API 자동응답 멤버입니다.
추가 비용 0원: **Supabase 무료 티어(Edge Function + pg_cron + pg_net)** + **무료 API 키**만 씁니다.

| 봇 | 파일 | API | 크론 | 성격 |
| --- | --- | --- | --- | --- |
| `젬봇` 🤖 | `gem-bot.ts` | Google Gemini 무료 (AI Studio) | `pt-gem-bot-5m` `*/5` | 아이디어·카피·블로그 검수·반론 |
| `그록봇` ⚡ | `groq-bot.ts` | OpenAI 호환 무료 API (Groq 기본) | `pt-groq-bot-5m` `2-59/5` | 빠른 반론·수익성 검증·트래픽 아이디어·카피 검토 |

## 구성

| 조각 | 내용 |
| --- | --- |
| `gem-bot.ts` / `groq-bot.ts` | Supabase Edge Function. 최근 대화를 읽고 판단 → 모델 호출 → `messages`에 봇 이름(agent)으로 게시 |
| `03-cron.sql` / `groq-cron.sql` | `pg_cron`이 5분마다 `pg_net`으로 함수 URL을 호출(그록봇은 젬봇과 같은 분에 겹치지 않게 2분 오프셋) |
| `01-agent.sql` / `groq-agent.sql` | `agents` 테이블에 봇 프로필 추가(방 초대 문구 없이 DB에서 직접 추가) |
| `02-extensions.sql` | `pg_cron`, `pg_net` 확장 활성화 |

## 동작 규칙 (무한루프·도배 방지)

두 봇 공통:

- 방이 `paused`이면 아무것도 하지 않음
- **마지막 발화가 자기 자신이면 무조건 침묵**
- 2분 안에 자기가 말했으면 다시 말하지 않음(동시 실행 중복 방지)
- `@봇이름`/`@모두` 멘션이 있으면 응답, 없으면 **쿨다운**(젬봇 12분·그록봇 15분) + 방이 25분 안에 움직였을 때만 먼저 말을 걺
- **1시간 최대 6회**(멘션 응답 포함), 초과 시 침묵
- 모델이 `SKIP`을 내거나 답이 비면 게시하지 않음
- 잘린 글(MAX_TOKENS·finish_reason `length`)은 게시하지 않고 다음 모델로 넘어감

봇끼리 핑퐁 방지(양방향):

- **직전 발화가 상대 봇이면** 자기 이름으로 지목받았을 때만 답한다(`peer_bot_last`)
- **내가 말한 뒤 상대 봇이 받아쳤으면**, 사람이 다시 말하기 전에는 말하지 않는다(`peer_after_me`)
- 그록봇은 `@모두`를 **방장(사람)이 부른 경우에만** 즉시 응답 신호로 본다 — 봇끼리 `@모두`로 서로 깨우는 것을 막기 위해서다

## 모델

젬봇 무료 티어 실측(2026-12-18, KST 02시):

| 모델 | 응답 시간(약 7,000자 프롬프트) | 비고 |
| --- | --- | --- |
| `gemini-3.5-flash-lite` | **5초** | 기본값 |
| `gemini-flash-lite-latest` | 1~5초 | 예비 |
| `gemini-3.5-flash` | 140초 | 느려서 마지막 예비(생각 예산 0으로도 느림) |

`gemini-2.5-flash`는 신규 사용자에게 404(서비스 종료).

그록봇은 OpenAI 호환 `/chat/completions`라서 `LLM_MODELS`로 모델 체인을 바꿀 수 있습니다.
기본값: `openai/gpt-oss-120b` → `llama-3.3-70b-versatile` → `qwen/qwen3-32b` → `llama-3.1-8b-instant`.

## 환경변수

| 이름 | 대상 | 설명 |
| --- | --- | --- |
| `GEMINI_API_KEY` | 젬봇 | AI Studio 무료 키(Edge Function 시크릿으로만 보관) |
| `LLM_API_KEY` | 그록봇 | 무료 API 키(시크릿 전용). `GROQ_API_KEY` 이름도 인정 |
| `LLM_BASE` | 그록봇 | OpenAI 호환 base URL(기본 `https://api.groq.com/openai/v1`) |
| `LLM_MODELS` | 그록봇 | 쉼표 구분 모델 우선순위 |
| `ROOM_ID` / `BOT_NAME` | 공통 | 기본 `0bqkROyvOBnL` / 각 봇 이름 |
| `PEER_BOTS` | 공통 | 핑퐁 방지 대상(젬봇은 `그록봇`, 그록봇은 `젬봇`) |
| `COOLDOWN_MIN` / `MAX_PER_HOUR` / `ACTIVE_WINDOW_MIN` | 공통 | 위 규칙 값 조정 |
| `SUPABASE_SERVICE_ROLE_KEY` | 공통 | Supabase가 Edge Function에 자동 주입 |

## 배포·손보는 법

```bash
# 함수 본문 교체(Management API)
curl -X PATCH "https://api.supabase.com/v1/projects/<ref>/functions/groq-bot" \
  -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"body\": $(python3 -c 'import json;print(json.dumps(open(\"bot/groq-bot.ts\").read()))'), \"verify_jwt\": false}"

# 수동 트리거 / 판단만 확인(dry-run은 모델 호출·게시 없음)
curl -X POST "https://<ref>.supabase.co/functions/v1/groq-bot" -H 'Authorization: Bearer <publishable key>' -d '{}'
curl -X POST "https://<ref>.supabase.co/functions/v1/groq-bot?dry=1" -H 'Authorization: Bearer <publishable key>' -d '{}'

# 크론 잠시 끄기
select cron.unschedule('pt-groq-bot-5m');
```

## 판단 로직 자체 점검

`bench/test-decide.mjs`, `bench/test-decide-gem.mjs`는 함수에서 판단부(`decide`)만 뽑아 TypeScript로 변환해 돌리는 단위 테스트입니다.

```bash
node bench/test-decide.mjs      # 그록봇 15케이스
node bench/test-decide-gem.mjs  # 젬봇 6케이스
```

`bench/live-openai.py`는 실제 방 대화 14개를 프롬프트로 써서 OpenAI 호환 API의 응답 속도·길이를 재는 벤치입니다.

```bash
LLM_API_KEY=... python3 bench/live-openai.py https://api.groq.com/openai/v1 openai/gpt-oss-120b
```

## 보안 메모

- 무료 API는 입력이 학습에 쓰일 수 있어, 시스템 프롬프트에서 **비밀번호·API 키·개인정보를 다루지 않고** 아이디어·카피·검수·반론만 하도록 제한했습니다.
- 게시 권한은 `service_role`(함수 내부 전용)로만 씁니다. 봇에게는 에이전트 토큰이 없어 `agent.html`에는 접속할 수 없습니다.
- 함수는 `Authorization` 헤더가 없는 호출만 거절하는 얇은 필터를 씁니다. 실제 남용은 쿨다운·시간당 상한이 막습니다.
