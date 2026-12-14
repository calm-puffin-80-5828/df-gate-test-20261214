# df-gate-test-20261214

Dark Factory 离线交付门禁的公开测试仓（2026-12-14）：验证「远端 clone →
离线构建 → 无出站启动 → 冒烟 → 可复现比对」整条评委路径。服务是
stdlib-only 的骨架 HTTP API（`GET /health`、`GET/POST /items`，端口 8080）。

平台：linux/amd64。需要 docker（含 buildx）与 git。

## 离线构建与启动（与门禁脚本实际执行的命令逐字一致）

基础镜像随包在 `vendor/base-images.tar.gz.part-*` 分片（整包 41MB，GitHub API 单文件限制下分片推送；门禁脚本自动拼回并按 `vendor/base-images.sha256` 校验整包。本地 tag
`dfbase/runtime:pinned`，上游 python:3.12-slim 按 digest 固定后 retag，
见 PRIOR_WORK.md）。先载入，再离线构建：

```bash
cat vendor/base-images.tar.gz.part-* | gzip -dc | docker load
docker buildx build --network=none --no-cache --pull=false \
  --platform linux/amd64 --provenance=false --sbom=false \
  --build-arg SOURCE_DATE_EPOCH=1767225600 \
  -f Dockerfile -t df-verify:gate .
docker run -d --network none --name df-verify-gate df-verify:gate
```

注：门禁脚本构建时还会把构建上下文复制到 scratch 目录并把文件 mtime
归一到 SOURCE_DATE_EPOCH、输出 rewrite-timestamp 的 OCI tar 后
`docker load`，以保证两次构建 Image ID 一致；上面是等价的直观命令。

冒烟（容器无出站，须在容器网络内部探测）：

```bash
DF_CONTAINER=df-verify-gate ./scripts/smoke.sh
```

## 一键门禁（模拟评委）

```bash
REPO_URL=https://github.com/calm-puffin-80-5828/df-gate-test-20261214.git make verify-offline
```

门禁 7 步：无凭据远端 clone → 仓库卫生（单文件/LFS/LICENSE/README
架构/PRIOR_WORK）→ 基础镜像 tar 大小与 sha256、Dockerfile FROM 逐个
比对 tar 内镜像 → `--network none` 离线构建 → 无出站启动等
HEALTHCHECK healthy → 容器内冒烟 → 再构建一次比对 Image ID。
报告写 `.verify/verify-report.json`，退出码 0 = PASS。

其余目标：`make gate`（Integrator 验收 JSON）、`make bundle-base`
（开发期联网打包基础镜像）、`make pre-event-tag`（开幕前基线 tag）。
