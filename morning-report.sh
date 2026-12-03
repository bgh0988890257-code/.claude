#!/bin/bash
# 晨報 - Claude Code 会话启动时的 GitHub PR/Issue 摘要

set -euo pipefail

INPUT=$(cat)
SOURCE=$(echo "$INPUT" | jq -r '.source // "unknown"' 2>/dev/null || echo "unknown")

if [[ "$SOURCE" != "startup" ]]; then
  exit 0
fi

REPO="bgh0988890257-code/.claude"
API_BASE="https://api.github.com"
CACHE_FILE="/tmp/claude-morning-report.cache"
CACHE_TTL=14400

GITHUB_TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
TOKEN_FILE="${HOME}/.claude/.github_token"
if [[ -z "$GITHUB_TOKEN" && -f "$TOKEN_FILE" ]]; then
  GITHUB_TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null | tr -d '[:space:]')
fi

github_api() {
  local endpoint="$1"
  local args=(-s --max-time 10 --connect-timeout 5)
  args+=(-H "Accept: application/vnd.github.v3+json")
  args+=(-H "X-GitHub-Api-Version: 2022-11-28")
  if [[ -n "$GITHUB_TOKEN" ]]; then
    args+=(-H "Authorization: Bearer $GITHUB_TOKEN")
  fi
  curl "${args[@]}" "${API_BASE}${endpoint}"
}

to_beijing() {
  local iso="$1"
  TZ="Asia/Shanghai" date -d "${iso}" +"%m/%d %H:%M" 2>/dev/null || echo "${iso:0:10}"
}

now=$(date +%s)
use_cache=false
CACHED=false

if [[ -f "$CACHE_FILE" ]]; then
  cache_ts=$(jq -r '.timestamp // 0' "$CACHE_FILE" 2>/dev/null || echo 0)
  age=$(( now - cache_ts ))
  if (( age < CACHE_TTL )); then
    use_cache=true
  fi
fi

if [[ "$use_cache" == "true" ]]; then
  PR_JSON=$(jq -c '.prs' "$CACHE_FILE" 2>/dev/null || echo "[]")
  ISSUE_JSON=$(jq -c '.issues' "$CACHE_FILE" 2>/dev/null || echo "[]")
  CACHED=true
else
  PR_JSON=$(github_api "/repos/${REPO}/pulls?state=open&per_page=10&sort=updated&direction=desc" 2>/dev/null || echo "[]")
  if ! echo "$PR_JSON" | jq -e 'type == "array"' >/dev/null 2>&1; then
    PR_JSON="[]"
  fi

  ALL_ISSUES=$(github_api "/repos/${REPO}/issues?state=open&per_page=20&sort=updated&direction=desc" 2>/dev/null || echo "[]")
  if ! echo "$ALL_ISSUES" | jq -e 'type == "array"' >/dev/null 2>&1; then
    ALL_ISSUES="[]"
  fi
  ISSUE_JSON=$(echo "$ALL_ISSUES" | jq '[.[] | select(.pull_request == null)] | .[0:10]' 2>/dev/null || echo "[]")

  jq -n \
    --argjson prs "$PR_JSON" \
    --argjson issues "$ISSUE_JSON" \
    --argjson ts "$now" \
    '{timestamp: $ts, prs: $prs, issues: $issues}' \
    > "$CACHE_FILE" 2>/dev/null || true
fi

BEIJING_NOW=$(TZ="Asia/Shanghai" date "+%Y年%m月%d日 %H:%M")
WEEKDAY=$(TZ="Asia/Shanghai" date "+%u")
case "$WEEKDAY" in
  1) WD="周一" ;; 2) WD="周二" ;; 3) WD="周三" ;;
  4) WD="周四" ;; 5) WD="周五" ;; 6) WD="周六" ;; 7) WD="周日" ;;
  *) WD="" ;;
esac

PR_COUNT=$(echo "$PR_JSON" | jq 'length' 2>/dev/null || echo 0)
ISSUE_COUNT=$(echo "$ISSUE_JSON" | jq 'length' 2>/dev/null || echo 0)

echo "╔══════════════════════════════════════════════════════╗"
printf "║  早安晨報 %-38s║\n" "${BEIJING_NOW} ${WD}"
echo "╚══════════════════════════════════════════════════════╝"
echo ""
echo "  仓库：${REPO}"
[[ "$CACHED" == "true" ]] && echo "  （使用缓存数据）"
echo ""

if (( PR_COUNT == 0 )); then
  echo "  拉取请求（PR）：暂无开放中的 PR"
else
  echo "  拉取请求（PR）：共 ${PR_COUNT} 个开放中"
  echo "$PR_JSON" | jq -r '.[] | [.number, .title, .user.login, .draft, .updated_at, .head.ref] | @tsv' 2>/dev/null | \
  while IFS=$'\t' read -r num title author draft updated branch; do
    status="待审核"
    [[ "$draft" == "true" ]] && status="草稿  "
    updated_bj=$(to_beijing "$updated")
    printf "  ├─ PR #%-3s  %s\n" "$num" "$title"
    printf "  │   作者:%-18s 分支:%s\n" "$author" "$branch"
    printf "  │   状态:%-6s  更新:%s\n" "$status" "$updated_bj"
    echo  "  │"
  done
fi

echo ""

if (( ISSUE_COUNT == 0 )); then
  echo "  议题（Issue）：暂无开放中的 Issue"
else
  echo "  议题（Issue）：共 ${ISSUE_COUNT} 个开放中"
  echo "$ISSUE_JSON" | jq -r '.[] | [.number, .title, .user.login, .updated_at] | @tsv' 2>/dev/null | \
  while IFS=$'\t' read -r num title author updated; do
    updated_bj=$(to_beijing "$updated")
    printf "  ├─ #%-4s  %s\n" "$num" "$title"
    printf "  │   作者:%-18s 更新:%s\n" "$author" "$updated_bj"
    echo  "  │"
  done
fi

echo ""
CURRENT_BRANCH=$(git -C /home/user/.claude branch --show-current 2>/dev/null || echo "未知")
echo "  当前分支：${CURRENT_BRANCH}"
echo "══════════════════════════════════════════════════════════"
echo ""

exit 0
