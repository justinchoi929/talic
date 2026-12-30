# 本机可单独给 Talic 准备新版 SDK，显式指定的开发目录优先。
ifneq (,$(wildcard .build/CommandLineTools/usr/bin/swiftc))
export DEVELOPER_DIR ?= $(CURDIR)/.build/CommandLineTools
endif

.PHONY: all app test screenshots bench scroll idle capacity verify test-update test-paste

all: app

app:
	./Scripts/build.sh

test:
	./Scripts/check.sh

screenshots:
	./Scripts/check.sh --screens

bench:
	./Scripts/check.sh --bench

scroll:
	./Scripts/check.sh --scroll

idle:
	./Scripts/check.sh --idle

verify:
	./Scripts/check.sh -AppleLanguages '(zh-Hans)' --screens --bench
	.build/checks/TalicChecks -AppleLanguages '(en)' --screens
	./Scripts/build.sh
	./Scripts/verify-bundle.sh
	./Scripts/check-updates.sh

test-update:
	./Scripts/check-updates.sh

test-paste:
	./Scripts/check-paste.sh

capacity:
	./Scripts/check.sh --capacity
