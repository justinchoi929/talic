# 本机可单独给 Talic 准备新版 SDK，显式指定的开发目录优先。
ifneq (,$(wildcard .build/CommandLineTools/usr/bin/swiftc))
export DEVELOPER_DIR ?= $(CURDIR)/.build/CommandLineTools
endif

.PHONY: all app test screenshots bench scroll idle capacity verify test-update test-paste test-recording

all: app

app:
	./scripts/build.sh

test:
	./scripts/check.sh

screenshots:
	./scripts/check.sh --screens

bench:
	./scripts/check.sh --bench

scroll:
	./scripts/check.sh --scroll

idle:
	./scripts/check.sh --idle

verify:
	./scripts/check.sh -AppleLanguages '(zh-Hans)' --screens --bench
	.build/checks/TalicChecks -AppleLanguages '(en)' --screens
	./scripts/build.sh
	./scripts/verify-bundle.sh
	./scripts/check-updates.sh

test-update:
	./scripts/check-updates.sh

test-paste:
	./scripts/check-paste.sh

capacity:
	./scripts/check.sh --capacity

test-recording:
	./scripts/check.sh --live-recording
