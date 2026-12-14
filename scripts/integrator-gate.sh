#!/usr/bin/env bash
# integrator-gate.sh — Integrator 验收门禁接入
#
# Integrator 每轮验收前调用本脚本，stdout 输出一行 JSON，编排器按 verdict 分流：
#   accept    → 通过，进入下一 stage
#   reject    → 打回 reject_to 指定的角色，附 reasons
#   degraded  → 打回次数已达上限，降级通过并写入账本，不再循环
#
# 用法:
#   GATE_ROUND=1 REPO_URL=https://github.com/<user>/<repo>.git ./scripts/integrator-gate.sh
#
# 环境变量:
#   GATE_ROUND        当前是第几轮验收（从 1 起），默认 1
#   GATE_MAX_ROUNDS   最多打回几轮，默认 2
#   LEDGER_APPEND_CMD 可选。命令，收到结论 JSON 的文件路径作为 $1，
#                     用于写入哈希链账本。例: LEDGER_APPEND_CMD="./scripts/ledger-append.sh"
#   其余变量透传给 verify-offline.sh（REPO_URL / LOCAL / BUILD_EXTRA ...）
#
# 退出码: 0 = accept 或 degraded；1 = reject；2 = 环境错误
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
GATE_ROUND="${GATE_ROUND:-1}"
GATE_MAX_ROUNDS="${GATE_MAX_ROUNDS:-2}"
WORK="${WORK:-$PWD/.verify}"
REPORT="$WORK/verify-report.json"
VERDICT_FILE="$WORK/gate-verdict.json"
mkdir -p "$WORK"

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '; }

# 失败项 → 打回给谁
owner_of() {
  case "$1" in
    clone|LICENSE|README*|"单文件大小"|"LFS 指针"|"PRIOR_WORK.md")
      echo "Integrator" ;;                     # 仓库卫生，Integrator 自己修
    "冒烟测试")
      echo "Implementer+TestReviewer" ;;       # 实现问题 + 测试没拦住
    *)
      echo "Implementer" ;;                    # 构建/FROM/tar/启动/可复现
  esac
}

"$HERE/verify-offline.sh" >"$WORK/gate-stdout.log" 2>&1
GATE_RC=$?
[ "$GATE_RC" -eq 2 ] && { echo '{"verdict":"error","detail":"verify-offline 环境/参数错误，见 .verify/gate-stdout.log"}'; exit 2; }
[ -f "$REPORT" ] || { echo '{"verdict":"error","detail":"未生成 verify-report.json"}'; exit 2; }

# 从报告里抽 FAIL 项（报告是我们自己生成的格式，逐行解析足够）
REASONS=""; OWNERS=""; FAIL_COUNT=0
while IFS= read -r line; do
  case "$line" in
    *'"status":"FAIL"'*)
      FAIL_COUNT=$((FAIL_COUNT+1))
      CHECK=$(printf '%s' "$line" | sed -E 's/.*"check":"([^"]*)".*/\1/')
      DETAIL=$(printf '%s' "$line" | sed -E 's/.*"detail":"([^"]*)".*/\1/')
      OWNER=$(owner_of "$CHECK")
      [ -n "$REASONS" ] && REASONS="$REASONS,"
      REASONS="$REASONS{\"check\":\"$(json_escape "$CHECK")\",\"detail\":\"$(json_escape "$DETAIL")\",\"owner\":\"$OWNER\"}"
      case " $OWNERS " in *" $OWNER "*) ;; *) OWNERS="$OWNERS $OWNER" ;; esac
      ;;
  esac
done < "$REPORT"

if [ "$FAIL_COUNT" -eq 0 ]; then
  VERDICT=accept; REJECT_TO=""
elif [ "$GATE_ROUND" -gt "$GATE_MAX_ROUNDS" ]; then
  VERDICT=degraded; REJECT_TO=""   # 超上限：降级通过，避免死循环烧额度
else
  VERDICT=reject; REJECT_TO=$(printf '%s' "$OWNERS" | sed 's/^ //; s/ /,/g')
fi

COMMIT=$(sed -nE 's/.*"commit": "([^"]*)".*/\1/p' "$REPORT" | head -1)
DURATION=$(sed -nE 's/.*"duration_s": ([0-9]+).*/\1/p' "$REPORT" | head -1)

printf '{"verdict":"%s","round":%s,"max_rounds":%s,"reject_to":"%s","fail_count":%s,"reasons":[%s],"commit":"%s","duration_s":%s,"report":"%s"}\n' \
  "$VERDICT" "$GATE_ROUND" "$GATE_MAX_ROUNDS" "$(json_escape "$REJECT_TO")" \
  "$FAIL_COUNT" "$REASONS" "$(json_escape "$COMMIT")" "${DURATION:-0}" \
  "$(json_escape "$REPORT")" > "$VERDICT_FILE"

# 写账本（失败不影响门禁结论，但要留痕）
if [ -n "${LEDGER_APPEND_CMD:-}" ]; then
  # shellcheck disable=SC2086
  $LEDGER_APPEND_CMD "$VERDICT_FILE" >>"$WORK/gate-stdout.log" 2>&1 \
    || echo "WARN: LEDGER_APPEND_CMD 执行失败" >>"$WORK/gate-stdout.log"
fi

cat "$VERDICT_FILE"
[ "$VERDICT" = "reject" ] && exit 1 || exit 0
