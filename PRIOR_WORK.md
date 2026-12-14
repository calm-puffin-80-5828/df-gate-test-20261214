# Prior Work Disclosure

本仓库是 Dark Factory 离线交付门禁的测试仓（2026-12-14 建），
全部内容在开幕（2026-12-15 01:00 CST）**之前**完成，主动披露如下。

开幕前基线：tag `pre-event-baseline`（`make pre-event-tag` 打，指向本仓基线 commit）。
开幕后的全部工作：`git log pre-event-baseline..HEAD`。

| 组件 | 路径 | 开幕前状态 | 说明 |
|---|---|---|---|
| 骨架服务 | `service.py`、`test_service.py` | 已完成 | stdlib-only HTTP API，离线证明用 |
| 离线交付门禁 | `scripts/verify-offline.sh`、`scripts/integrator-gate.sh`、`scripts/bundle-base.sh`、`scripts/smoke.sh`、`verify.mk` | 已完成 | 无网构建 / 启动 / 冒烟 / 可复现比对；构建段 2026-12-14 本地适配为 buildx 可复现参数 |
| 基础镜像随包 | `vendor/base-images.tar.gz.part-*`（整包分片，门禁拼回校验）、`vendor/base-images.sha256` | 已完成 | 上游 `python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016` 按 digest 拉取后 retag 为本地 `dfbase/runtime:pinned` 打包 |
| 依赖随包 | `wheels/packaging-26.4-py3-none-any.whl` | 已完成 | `pip install --no-index` 离线安装 |

**开幕后新写**：赛题相关的全部应用代码、测试、Dockerfile 业务层，以及所有 agent 运行产物（本测试仓本身不含赛题代码）。

主办方书面确认（构建期可调模型 API、最终服务无出站、依赖随包）：邮件存档在参赛方本地。
关于预构建 harness 的披露问题已于 2026-12-12 邮件询问，回复后更新本节。
