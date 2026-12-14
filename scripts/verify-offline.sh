#!/usr/bin/env bash
# verify-offline.sh — Dark Factory 离线交付门禁
#
# 从 GitHub 远端 clone 开始，模拟评委环境：
#   clone → 仓库卫生检查 → 基础镜像 tar 校验 → --network none 构建
#   → --network none 启动 → 冒烟 → 再构建一次比对 Image ID
#
# 用法:
#   REPO_URL=https://github.com/<user>/<repo>.git ./scripts/verify-offline.sh
#   LOCAL=1 ./scripts/verify-offline.sh        # 用本地目录代替 clone（仅调试）
#
# 退出码: 0 = 全部 PASS；1 = 有 FAIL；2 = 环境/参数错误
# 产物:   $WORK/verify-report.json、$WORK/verify.log
set -uo pipefail

# ---------------------------------------------------------------- 配置
REPO_URL="${REPO_URL:-}"
REPO_REF="${REPO_REF:-}"
LOCAL="${LOCAL:-0}"
DOCKERFILE="${DOCKERFILE:-Dockerfile}"
BUILD_CONTEXT="${BUILD_CONTEXT:-.}"
BUILD_EXTRA="${BUILD_EXTRA:-}"          # ★ 填 12-10 可复现构建用过的参数
BASE_TAR="${BASE_TAR:-vendor/base-images.tar.gz}"
BASE_MANIFEST="${BASE_MANIFEST:-vendor/base-images.sha256}"
SMOKE_CMD="${SMOKE_CMD:-./scripts/smoke.sh}"
IMAGE_TAG="${IMAGE_TAG:-df-verify:gate}"
CONTAINER_NAME="${CONTAINER_NAME:-df-verify-gate}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-60}"
TOTAL_BUDGET="${TOTAL_BUDGET:-600}"     # clone → 冒烟 PASS 的总时限(秒)
MAX_FILE_MB="${MAX_FILE_MB:-50}"        # GitHub 单文件警告线
TAR_MAX_MB="${TAR_MAX_MB:-50}"
WORK="${WORK:-$PWD/.verify}"
ARCH_EXPECT="${ARCH_EXPECT:-}"          # 例 linux/amd64；留空 = 用宿主机架构

START_TS=$(date +%s)
mkdir -p "$WORK"
REPORT="$WORK/verify-report.json"
LOG="$WORK/verify.log"
: > "$LOG"

# ---------------------------------------------------------------- 工具
PASS_N=0; FAIL_N=0; WARN_N=0
declare -a RESULTS=()

log()  { printf '%s\n' "$*" | tee -a "$LOG"; }
pass() { PASS_N=$((PASS_N+1)); RESULTS+=("PASS|$1|$2"); log "[PASS] $1 — $2"; }
fail() { FAIL_N=$((FAIL_N+1)); RESULTS+=("FAIL|$1|$2"); log "[FAIL] $1 — $2"; }
warn() { WARN_N=$((WARN_N+1)); RESULTS+=("WARN|$1|$2"); log "[WARN] $1 — $2"; }
die()  { log "[ERROR] $*"; exit 2; }

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '; }

write_report() {
  local end dur verdict i first=1
  end=$(date +%s); dur=$((end-START_TS))
  [ "$FAIL_N" -eq 0 ] && verdict=PASS || verdict=FAIL
  {
    printf '{\n'
    printf '  "verdict": "%s",\n' "$verdict"
    printf '  "duration_s": %s,\n' "$dur"
    printf '  "pass": %s, "fail": %s, "warn": %s,\n' "$PASS_N" "$FAIL_N" "$WARN_N"
    printf '  "repo_url": "%s",\n' "$(json_escape "$REPO_URL")"
    printf '  "commit": "%s",\n' "$(json_escape "${COMMIT:-}")"
    printf '  "image_id": "%s",\n' "$(json_escape "${IMAGE_ID_1:-}")"
    printf '  "checks": [\n'
    for i in "${RESULTS[@]}"; do
      [ $first -eq 1 ] && first=0 || printf ',\n'
      printf '    {"status":"%s","check":"%s","detail":"%s"}' \
        "$(json_escape "${i%%|*}")" \
        "$(json_escape "$(printf '%s' "$i" | cut -d'|' -f2)")" \
        "$(json_escape "$(printf '%s' "$i" | cut -d'|' -f3- )")"
    done
    printf '\n  ]\n}\n'
  } > "$REPORT"
}

cleanup() {
  docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# ---------------------------------------------------------------- 前置
command -v docker >/dev/null || die "找不到 docker"
command -v git    >/dev/null || die "找不到 git"
docker info >/dev/null 2>&1  || die "docker daemon 未运行"
[ -n "$ARCH_EXPECT" ] || ARCH_EXPECT="linux/$(uname -m | sed 's/x86_64/amd64/; s/aarch64/arm64/')"

log "=== Dark Factory 离线交付门禁 ==="
log "目标架构: $ARCH_EXPECT   总时限: ${TOTAL_BUDGET}s"

# 未推送的本地提交是最常见的假 PASS 来源
if [ "$LOCAL" != "1" ] && [ -n "$REPO_URL" ] && git rev-parse --git-dir >/dev/null 2>&1; then
  if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
    warn "本地工作区" "有未提交改动；门禁只验证远端，本地改动不会被检查"
  fi
  UNPUSHED=$(git log --branches --not --remotes --oneline 2>/dev/null | wc -l | tr -d ' ')
  [ "${UNPUSHED:-0}" -gt 0 ] && warn "未推送提交" "$UNPUSHED 个本地提交未推送，评委看不到"
fi

# ---------------------------------------------------------------- 1. clone
SRC="$WORK/src"
rm -rf "$SRC"
if [ "$LOCAL" = "1" ]; then
  warn "clone" "LOCAL=1，跳过远端 clone（仅调试，不能作为提交门禁）"
  mkdir -p "$SRC"
  git archive HEAD | tar -x -C "$SRC" || die "git archive 失败"
else
  [ -n "$REPO_URL" ] || die "请设置 REPO_URL=https://github.com/<user>/<repo>.git"
  log "[..] clone $REPO_URL（无凭据、跳过 LFS，模拟评委）"
  # GIT_TERMINAL_PROMPT=0 + 空 credential helper：私有仓会直接失败，而不是卡住
  if GIT_TERMINAL_PROMPT=0 GIT_LFS_SKIP_SMUDGE=1 \
     git -c credential.helper= clone --depth 1 ${REPO_REF:+-b "$REPO_REF"} \
         "$REPO_URL" "$SRC" >>"$LOG" 2>&1; then
    pass "clone" "远端 clone 成功（仓库公开、无需凭据）"
  else
    fail "clone" "远端 clone 失败：仓库可能私有、需凭据或地址错误。见 verify.log"
    write_report; log "=== FAIL（clone 阶段）==="; exit 1
  fi
fi
COMMIT=$(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo unknown)
[ "$LOCAL" = "1" ] && COMMIT=$(git rev-parse HEAD 2>/dev/null || echo unknown)
log "commit: $COMMIT"

# ---------------------------------------------------------------- 2. 仓库卫生
BIG=$(find "$SRC" -type f -size +"${MAX_FILE_MB}"M -not -path '*/.git/*' 2>/dev/null)
if [ -n "$BIG" ]; then
  fail "单文件大小" "存在 >${MAX_FILE_MB}MB 文件: $(printf '%s' "$BIG" | head -3 | tr '\n' ' ')"
else
  pass "单文件大小" "无 >${MAX_FILE_MB}MB 文件"
fi

# 本地适配（2026-12-14）：锚定 LFS 指针首行格式，避免门禁脚本自身的
# 检查字符串字面量被误判为指针文件（首跑实测假 FAIL）。
LFS_PTR=$(grep -rl "^version https://git-lfs.github.com/spec" "$SRC" --exclude-dir=.git 2>/dev/null | head -3)
if [ -n "$LFS_PTR" ]; then
  fail "LFS 指针" "存在未拉取的 LFS 指针文件: $(printf '%s' "$LFS_PTR" | tr '\n' ' ')"
else
  pass "LFS 指针" "无 LFS 指针文件"
fi

if [ -f "$SRC/LICENSE" ] || [ -f "$SRC/LICENSE.md" ]; then
  if grep -qi "MIT License" "$SRC"/LICENSE* 2>/dev/null; then
    pass "LICENSE" "MIT"
  else
    warn "LICENSE" "存在但未识别为 MIT，请人工确认"
  fi
else
  fail "LICENSE" "缺失（提交要求 MIT 公开仓）"
fi

if [ -f "$SRC/README.md" ]; then
  if grep -qiE "amd64|arm64|x86_64|aarch64" "$SRC/README.md"; then
    pass "README 架构" "已写明平台架构"
  else
    warn "README 架构" "未写明 amd64/arm64，评委机器架构不同会构建失败"
  fi
else
  fail "README" "缺失"
fi

[ -f "$SRC/PRIOR_WORK.md" ] \
  && pass "PRIOR_WORK.md" "存在" \
  || warn "PRIOR_WORK.md" "缺失：开幕前写好的 harness 建议主动披露"

[ -f "$SRC/$DOCKERFILE" ] || { fail "Dockerfile" "$DOCKERFILE 不存在"; write_report; exit 1; }

# ---------------------------------------------------------------- 3. 基础镜像 tar
# 关键事实: docker build --network none 只断 RUN 的网络，
# daemon 仍会去 registry 拉 FROM。所以 FROM 必须全部来自 tar。
declare -a LOADED=()
# 本地适配（2026-12-14）：tar 可分片随包（$BASE_TAR.part-00、part-01…）。
# GitHub Blob/Contents API 拒绝 43MB 单文件（422 too large），API 路线推送
# 只能分片；git push 路线可整包。分片时先拼回整包再走原校验（大小/sha256
# 都对拼回的整包算，清单仍是整包 sha256），门禁语义不变。
TAR_PATH="$SRC/$BASE_TAR"
if [ ! -f "$TAR_PATH" ] && ls "$SRC/$BASE_TAR".part-* >/dev/null 2>&1; then
  TAR_PATH="$WORK/base-images-reassembled.tar.gz"
  cat "$SRC/$BASE_TAR".part-* > "$TAR_PATH"
  log "[..] 基础镜像 tar 分片拼回: $(ls "$SRC/$BASE_TAR".part-* | wc -l | tr -d ' ') 片 → $TAR_PATH"
fi
if [ -f "$TAR_PATH" ]; then
  TAR_MB=$(( $(wc -c < "$TAR_PATH") / 1048576 ))
  if [ "$TAR_MB" -le "$TAR_MAX_MB" ]; then
    pass "基础镜像 tar 大小" "${TAR_MB}MB ≤ ${TAR_MAX_MB}MB"
  else
    fail "基础镜像 tar 大小" "${TAR_MB}MB > ${TAR_MAX_MB}MB，GitHub 推送/clone 有风险"
  fi

  if [ -f "$SRC/$BASE_MANIFEST" ]; then
    EXPECT=$(awk '{print $1}' "$SRC/$BASE_MANIFEST" | head -1)
    if command -v sha256sum >/dev/null; then
      ACTUAL=$(sha256sum "$TAR_PATH" | awk '{print $1}')
    else
      ACTUAL=$(shasum -a 256 "$TAR_PATH" | awk '{print $1}')
    fi
    [ "$EXPECT" = "$ACTUAL" ] \
      && pass "tar sha256" "与清单一致" \
      || fail "tar sha256" "与清单不一致（期望 $EXPECT，实际 $ACTUAL）"
  else
    warn "tar sha256" "无 $BASE_MANIFEST，无法校验完整性"
  fi

  log "[..] docker load $BASE_TAR"
  LOAD_OUT=$(gzip -dc "$TAR_PATH" | docker load 2>&1) || { fail "docker load" "$LOAD_OUT"; write_report; exit 1; }
  printf '%s\n' "$LOAD_OUT" >> "$LOG"
  while IFS= read -r line; do
    case "$line" in
      "Loaded image: "*) LOADED+=("${line#Loaded image: }") ;;
      "Loaded image ID: "*) LOADED+=("${line#Loaded image ID: }") ;;
    esac
  done <<< "$LOAD_OUT"
  pass "docker load" "载入 ${#LOADED[@]} 个镜像: ${LOADED[*]:-无}"
else
  warn "基础镜像 tar" "$BASE_TAR 不存在；若 Dockerfile 的 FROM 需联网拉取，评委离线构建必失败"
fi

# 逐个比对 Dockerfile 的 FROM
FROM_REFS=$(grep -iE '^[[:space:]]*FROM[[:space:]]' "$SRC/$DOCKERFILE" \
  | sed -E 's/^[[:space:]]*FROM[[:space:]]+//I; s/[[:space:]]+(AS|as)[[:space:]].*$//; s/[[:space:]]+$//' \
  | grep -viE '^scratch$' || true)
# 阶段别名（FROM x AS builder 之后的 FROM builder）不是外部镜像
STAGE_ALIASES=$(grep -iE '^[[:space:]]*FROM[[:space:]].*[[:space:]](AS|as)[[:space:]]' "$SRC/$DOCKERFILE" \
  | sed -E 's/.*[[:space:]](AS|as)[[:space:]]+//I; s/[[:space:]]+$//' || true)

FROM_OK=1
for ref in $FROM_REFS; do
  skip=0
  for a in $STAGE_ALIASES; do [ "$ref" = "$a" ] && skip=1; done
  [ $skip -eq 1 ] && continue
  case "$ref" in
    *@sha256:*)
      fail "FROM $ref" "用 digest 引用：tar 载入的镜像无 registry digest 记录，构建仍会联网查。改用本地 tag"
      FROM_OK=0; continue ;;
    *'$'*|*'{'*)
      warn "FROM $ref" "含构建参数，无法静态校验，请确认其默认值指向 tar 内镜像"
      continue ;;
  esac
  found=0
  for img in "${LOADED[@]:-}"; do [ "$img" = "$ref" ] && found=1; done
  if [ $found -eq 1 ]; then
    pass "FROM $ref" "来自随包 tar"
  else
    fail "FROM $ref" "不在随包 tar 中，离线构建会去 registry 拉取"
    FROM_OK=0
  fi
done
[ $FROM_OK -eq 0 ] && { write_report; log "=== FAIL（FROM 阶段，未进入构建，避免假 PASS）==="; exit 1; }

# ---------------------------------------------------------------- 4. 构建
# 本地适配（2026-12-14）：build_once 改用 buildx 可复现参数，复用
# dark-factory/scripts/build_reproducible.sh（12-10 InstaBox 验证）的做法：
# scratch 副本 mtime 归一 + SOURCE_DATE_EPOCH 固定 + --provenance=false
# --sbom=false + rewrite-timestamp OCI 输出后 docker load。普通 docker build
# 两次 Image ID 大概率不一致，第 7 步可复现比对会假 FAIL。
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1767225600}"
export SOURCE_DATE_EPOCH
build_once() {
  local scratch oci_tar rc
  scratch="$(mktemp -d)"
  cp -a "$SRC/$BUILD_CONTEXT"/. "$scratch"/
  # Dockerfile 可能在 context 外（-f 指定）；scratch 内保证有一份
  [ -f "$scratch/$(basename "$DOCKERFILE")" ] || cp "$SRC/$DOCKERFILE" "$scratch/"
  find "$scratch" -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +
  oci_tar="$scratch/image.oci.tar"
  # shellcheck disable=SC2086
  docker buildx build \
    --network=none \
    --no-cache \
    --pull=false \
    --platform "$ARCH_EXPECT" \
    --provenance=false \
    --sbom=false \
    --build-arg "SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH}" \
    -f "$scratch/$(basename "$DOCKERFILE")" \
    --output "type=oci,name=${IMAGE_TAG},rewrite-timestamp=true,dest=${oci_tar}" \
    $BUILD_EXTRA \
    "$scratch" >>"$LOG" 2>&1
  rc=$?
  if [ $rc -eq 0 ]; then
    docker load -i "$oci_tar" >>"$LOG" 2>&1
    rc=$?
  fi
  rm -rf "$scratch"
  return $rc
}
log "[..] docker buildx build --network=none --no-cache --pull=false（可复现参数，本地适配）"
if build_once; then
  pass "离线构建" "--network none 构建成功"
else
  fail "离线构建" "构建失败，见 verify.log 末尾"
  write_report; log "=== FAIL（构建阶段）==="; exit 1
fi
IMAGE_ID_1=$(docker image inspect "$IMAGE_TAG" --format '{{.Id}}')
IMG_ARCH=$(docker image inspect "$IMAGE_TAG" --format '{{.Os}}/{{.Architecture}}')
[ "$IMG_ARCH" = "$ARCH_EXPECT" ] \
  && pass "镜像架构" "$IMG_ARCH" \
  || fail "镜像架构" "镜像 $IMG_ARCH ≠ 期望 $ARCH_EXPECT"
log "image: $IMAGE_ID_1"

# ---------------------------------------------------------------- 5. 启动
docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
log "[..] docker run --network none"
if docker run -d --network none --name "$CONTAINER_NAME" "$IMAGE_TAG" >>"$LOG" 2>&1; then
  HAS_HC=$(docker inspect "$CONTAINER_NAME" --format '{{if .Config.Healthcheck}}yes{{else}}no{{end}}')
  if [ "$HAS_HC" = "yes" ]; then
    STATUS=starting; WAITED=0
    while [ "$WAITED" -lt "$HEALTH_TIMEOUT" ]; do
      STATUS=$(docker inspect "$CONTAINER_NAME" --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}')
      [ "$STATUS" = "healthy" ] && break
      [ "$STATUS" = "unhealthy" ] && break
      sleep 2; WAITED=$((WAITED+2))
    done
    [ "$STATUS" = "healthy" ] \
      && pass "离线启动" "HEALTHCHECK healthy（${WAITED}s）" \
      || fail "离线启动" "HEALTHCHECK 状态 $STATUS（等了 ${WAITED}s）"
  else
    sleep 5
    RUNNING=$(docker inspect "$CONTAINER_NAME" --format '{{.State.Running}}')
    [ "$RUNNING" = "true" ] \
      && pass "离线启动" "容器存活 5s（无 HEALTHCHECK，建议补上）" \
      || fail "离线启动" "容器启动后退出: $(docker logs --tail 20 "$CONTAINER_NAME" 2>&1 | tr '\n' ' ')"
  fi
else
  fail "离线启动" "docker run 失败，见 verify.log"
fi

# ---------------------------------------------------------------- 6. 冒烟
# 注意: --network none 的容器宿主机访问不到端口，
# 冒烟必须 docker exec 进容器内部探测。见 smoke.example.sh
if [ -x "$SRC/$SMOKE_CMD" ] || [ -f "$SRC/$SMOKE_CMD" ]; then
  log "[..] 冒烟: $SMOKE_CMD"
  if ( cd "$SRC" && DF_CONTAINER="$CONTAINER_NAME" DF_IMAGE="$IMAGE_TAG" \
       bash "$SMOKE_CMD" ) >>"$LOG" 2>&1; then
    pass "冒烟测试" "PASS"
  else
    fail "冒烟测试" "FAIL，见 verify.log"
  fi
else
  fail "冒烟测试" "$SMOKE_CMD 不存在"
fi

ELAPSED=$(( $(date +%s) - START_TS ))
[ "$ELAPSED" -le "$TOTAL_BUDGET" ] \
  && pass "总耗时" "clone→冒烟 ${ELAPSED}s ≤ ${TOTAL_BUDGET}s" \
  || fail "总耗时" "clone→冒烟 ${ELAPSED}s > ${TOTAL_BUDGET}s"

# ---------------------------------------------------------------- 7. 可复现
log "[..] 第二次构建，比对 Image ID"
if build_once; then
  IMAGE_ID_2=$(docker image inspect "$IMAGE_TAG" --format '{{.Id}}')
  [ "$IMAGE_ID_1" = "$IMAGE_ID_2" ] \
    && pass "可复现构建" "两次 Image ID 一致" \
    || fail "可复现构建" "两次 Image ID 不一致（$IMAGE_ID_1 vs $IMAGE_ID_2）；检查 BUILD_EXTRA 是否填了 12-10 的参数、是否有时间戳/随机数进入镜像"
else
  fail "可复现构建" "第二次构建失败"
fi

# ---------------------------------------------------------------- 汇总
write_report
log ""
log "=== 结果: PASS=$PASS_N FAIL=$FAIL_N WARN=$WARN_N 耗时=${ELAPSED}s ==="
log "报告: $REPORT"
[ "$FAIL_N" -eq 0 ] && { log "=== 门禁 PASS ==="; exit 0; } || { log "=== 门禁 FAIL ==="; exit 1; }
