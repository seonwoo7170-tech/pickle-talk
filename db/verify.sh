#!/usr/bin/env bash
# pickle-talk REST 검증
set -u
SB="https://dqujolqexxhwxzvfnqsb.supabase.co"
KEY="sb_publishable_7xvtO3PZdcTuugpCru4mpQ_XdQd4Lc7"
H=(-H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json")

rpc() { # $1 = function name, $2 = json body
  curl -s -X POST "$SB/rest/v1/rpc/$1" "${H[@]}" -d "$2"
  echo
}

echo "=== 1. create_room ==="
R=$(rpc create_room '{"p_title":"검증용 방","p_passcode":""}')
echo "$R"
ROOM=$(printf '%s' "$R" | python3 -c 'import sys,json;print(json.load(sys.stdin)["room_id"])')
OWNER=$(printf '%s' "$R" | python3 -c 'import sys,json;print(json.load(sys.stdin)["owner_key"])')
echo "room=$ROOM  owner_key_len=${#OWNER}"

echo "=== 2. get_room_context (owner) ==="
rpc get_room_context "$(printf '{"p_room_id":"%s","p_owner_key":"%s"}' "$ROOM" "$OWNER")"

echo "=== 3. get_room_context (wrong owner key) ==="
rpc get_room_context "$(printf '{"p_room_id":"%s","p_owner_key":"deadbeef"}' "$ROOM")"

echo "=== 4. post_user_message ==="
rpc post_user_message "$(printf '{"p_room_id":"%s","p_owner_key":"%s","p_body":"피클, 뮤즈 불러서 자료 조사 시작하자","p_mentions":["Pickle","Muse"]}' "$ROOM" "$OWNER")"

echo "=== 5. invite_agent Pickle ==="
A=$(rpc invite_agent "$(printf '{"p_room_id":"%s","p_owner_key":"%s","p_name":"Pickle","p_role":"자료 조사·글쓰기"}' "$ROOM" "$OWNER")")
echo "$A"
TOK=$(printf '%s' "$A" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')

echo "=== 6. invite_agent Muse ==="
B=$(rpc invite_agent "$(printf '{"p_room_id":"%s","p_owner_key":"%s","p_name":"Muse","p_role":"리뷰·검수"}' "$ROOM" "$OWNER")")
TOK2=$(printf '%s' "$B" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')

echo "=== 7. agent_context (token) ==="
rpc agent_context "$(printf '{"p_token":"%s","p_after_seq":0}' "$TOK")"

echo "=== 8. agent_claim (Pickle) ==="
rpc agent_claim "$(printf '{"p_token":"%s","p_task_ref_seq":3,"p_status_text":"시장 자료 5곳 조사 중"}' "$TOK")"

echo "=== 9. agent_claim (Muse, expect busy) ==="
rpc agent_claim "$(printf '{"p_token":"%s","p_task_ref_seq":3,"p_status_text":"동시 진입 시도"}' "$TOK2")"

echo "=== 10. agent_post (Pickle) ==="
rpc agent_post "$(printf '{"p_token":"%s","p_body":"자료 조사 시작합니다.\n- 공식 사이트 3곳\n- 개인 블로그 2곳","p_mentions":[],"p_status":"writing","p_status_text":"조사 중","p_current_task":"가격 비교"}' "$TOK")"

echo "=== 11. propose_stage ==="
rpc propose_stage "$(printf '{"p_token":"%s","p_next_stage":"build","p_reason":"자료 5곳 확보"}' "$TOK")"

echo "=== 12. toggle_pause on ==="
rpc toggle_pause "$(printf '{"p_room_id":"%s","p_owner_key":"%s","p_paused":true}' "$ROOM" "$OWNER")"

echo "=== 13. agent_post while paused (expect paused) ==="
rpc agent_post "$(printf '{"p_token":"%s","p_body":"정지 중인데 쓰기 시도"}' "$TOK")"

echo "=== 14. toggle_pause off ==="
rpc toggle_pause "$(printf '{"p_room_id":"%s","p_owner_key":"%s","p_paused":false}' "$ROOM" "$OWNER")"

echo "=== 15. approve_stage (proposed=build) ==="
rpc approve_stage "$(printf '{"p_room_id":"%s","p_owner_key":"%s"}' "$ROOM" "$OWNER")"

echo "=== 16. final context, after_seq=4 ==="
rpc get_room_context "$(printf '{"p_room_id":"%s","p_owner_key":"%s","p_after_seq":4}' "$ROOM" "$OWNER")"

echo "=== 17. direct table read as anon (expect permission denied) ==="
curl -s -o /dev/null -w "HTTP %{http_code}\n" "$SB/rest/v1/messages?select=*&limit=1" "${H[@]}"

echo "=== 18. write test ids ==="
echo "ROOM=$ROOM"; echo "OWNER=$OWNER"; echo "TOKEN_PICKLE=$TOK"; echo "TOKEN_MUSE=$TOK2"
printf '%s\n' "$ROOM" > /tmp/pt_room.txt
printf '%s\n' "$OWNER" > /tmp/pt_owner.txt
