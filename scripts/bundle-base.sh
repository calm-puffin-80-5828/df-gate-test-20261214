#!/usr/bin/env bash
# bundle-base.sh — 把基础镜像打包随包（开发期联网跑一次）
#
# 做法: 按 digest 拉取上游镜像 → 改成本地专用 tag → docker save → gzip
# 之后 Dockerfile 的 FROM 写本地 tag，评委离线构建时由 verify-offline.sh
# 先 docker load，再 --pull=false 构建，全程不碰 registry。
#
# 用法:
#   BASE_MAP='python:3.12-slim@sha256:<digest>=dfbase/runtime:pinned' \
#     ./scripts/bundle-base.sh
#   多个镜像用空格分隔（builder 阶段的也要）:
#   BASE_MAP='golang:1.23@sha256:<d1>=dfbase/builder:pinned python:3.12-slim@sha256:<d2>=dfbase/runtime:pinned' \
#     ./scripts/bundle-base.sh
#
# 产物: vendor/base-images.tar.gz + vendor/base-images.sha256（两个都要提交）
set -euo pipefail

BASE_MAP="${BASE_MAP:-}"
OUT_TAR="${OUT_TAR:-vendor/base-images.tar.gz}"
OUT_MANIFEST="${OUT_MANIFEST:-vendor/base-images.sha256}"
TAR_MAX_MB="${TAR_MAX_MB:-50}"

[ -n "$BASE_MAP" ] || { echo "请设置 BASE_MAP='上游@sha256:digest=本地tag'"; exit 2; }
mkdir -p "$(dirname "$OUT_TAR")"

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | awk '{print $1}';
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

LOCAL_TAGS=()
for pair in $BASE_MAP; do
  UPSTREAM="${pair%%=*}"
  LOCAL_TAG="${pair##*=}"
  case "$UPSTREAM" in
    *@sha256:*) ;;
    *) echo "WARN: $UPSTREAM 未按 digest 固定，上游更新后不可复现" ;;
  esac
  echo "[..] pull $UPSTREAM"
  docker pull "$UPSTREAM"
  docker tag "$UPSTREAM" "$LOCAL_TAG"
  echo "[ok] $UPSTREAM -> $LOCAL_TAG"
  LOCAL_TAGS+=("$LOCAL_TAG")
done

echo "[..] docker save ${LOCAL_TAGS[*]} | gzip -9 > $OUT_TAR"
docker save "${LOCAL_TAGS[@]}" | gzip -9 > "$OUT_TAR"

SIZE_MB=$(( $(wc -c < "$OUT_TAR") / 1048576 ))
echo "tar 大小: ${SIZE_MB}MB"
if [ "$SIZE_MB" -gt "$TAR_MAX_MB" ]; then
  echo "FAIL: ${SIZE_MB}MB > ${TAR_MAX_MB}MB。换更小的基础镜像（alpine/distroless/静态二进制），"
  echo "      或只保留运行时镜像、把构建产物在开发期编译好随包。"
  exit 1
fi

printf '%s  %s\n' "$(sha256_of "$OUT_TAR")" "$(basename "$OUT_TAR")" > "$OUT_MANIFEST"
echo "[ok] $OUT_TAR"
echo "[ok] $OUT_MANIFEST"
echo
echo "下一步:"
echo "  1. Dockerfile 的 FROM 改成: ${LOCAL_TAGS[*]}"
echo "  2. git add $OUT_TAR $OUT_MANIFEST 并确认未被 .gitignore 排除"
echo "  3. REPO_URL=... make verify-offline"
