# verify.mk — 离线交付门禁 make 目标
# 注：Smart 原版 verify.mk 在 Quick 文件查看器无预览、未取回；本文件按其
# 回答描述的目标清单（verify-offline / verify-offline-local / gate /
# bundle-base / pre-event-tag）本地等价重写，2026-12-14。
# 用法：在主 Makefile 里 include verify.mk

.PHONY: verify-offline verify-offline-local gate bundle-base pre-event-tag

# 完整门禁：从远端 clone 模拟评委（REPO_URL 必填）
verify-offline:
	REPO_URL=$(REPO_URL) ./scripts/verify-offline.sh

# 本地调试版：git archive 代替 clone，不能作为提交门禁
verify-offline-local:
	LOCAL=1 ./scripts/verify-offline.sh

# Integrator 验收：输出一行 JSON verdict
gate:
	GATE_ROUND=$(or $(GATE_ROUND),1) REPO_URL=$(REPO_URL) ./scripts/integrator-gate.sh

# 开发期联网跑一次：基础镜像打包随包（BASE_MAP 必填）
bundle-base:
	BASE_MAP='$(BASE_MAP)' ./scripts/bundle-base.sh

# 开幕前基线 tag（2026-12-15 01:00 前跑）
pre-event-tag:
	git tag -f pre-event-baseline HEAD
	@echo "pre-event-baseline -> $$(git rev-parse HEAD)"
