# Run Ametsuyu Files checks locally.
#
# Flutter is not assumed on PATH: $(HOME)/flutter/bin is prepended when present.
# Targets:
#   make get      pub get
#   make analyze  static analysis
#   make test     unit/widget tests (no server; excludes integration)
#   make ci       Check the app and the optional NAS monitor.
#   make serve    boot the official quantum test server on :8080
#   make e2e      serve + run the integration-tagged tests against it
#   make e2e-opencloud  Run the OpenCloud tests on a disposable server.
#   make clean    flutter clean + drop the test-server work dir

SHELL := /bin/sh

# Prefer ~/flutter/bin if flutter isn't already resolvable.
FLUTTER_BIN := $(HOME)/flutter/bin
FLUTTER := $(shell command -v flutter 2>/dev/null || echo $(FLUTTER_BIN)/flutter)

FB_TEST_PORT ?= 8080
override FB_TEST_URL := http://127.0.0.1:$(FB_TEST_PORT)
export FB_TEST_PORT

.PHONY: get analyze test ci serve e2e e2e-opencloud clean

get:
	$(FLUTTER) pub get --enforce-lockfile

analyze: get
	$(FLUTTER) analyze --no-pub

# Unit + widget tests only. The integration tag is skip-by-default and also
# excluded here, so this needs no server.
test: get
	$(FLUTTER) test --no-pub --exclude-tags integration

ci: get analyze test
	python3 -B -m unittest discover -s tool/health

# Foreground server (Ctrl-C to stop). Idempotent setup happens inside the script.
serve:
	./tool/serve.sh run

# Boot the server in the background, wait for readiness, run the integration
# tests against it, then always stop the server.
e2e: get
	@./tool/serve.sh setup
	@python3 -c 'import socket, os; socket.socket().bind(("127.0.0.1", int(os.environ["FB_TEST_PORT"])))'
	@set -eu; \
	log=$$(mktemp); \
	./tool/serve.sh run > "$$log" 2>&1 & pid=$$!; \
	trap 'kill "$$pid" 2>/dev/null || true; wait "$$pid" 2>/dev/null || true; rm -f "$$log"' EXIT; \
	for attempt in $$(seq 1 60); do \
	  if ! kill -0 "$$pid" 2>/dev/null; then cat "$$log"; exit 1; fi; \
	  if curl --max-time 2 -fsS -o /dev/null "$(FB_TEST_URL)/" 2>/dev/null; then break; fi; \
	  if [ "$$attempt" = 60 ]; then cat "$$log"; exit 1; fi; \
	  sleep 1; \
	done; \
	FB_TEST_URL="$(FB_TEST_URL)" $(FLUTTER) test --no-pub --tags integration --run-skipped -j 1 test/integration

# Requires Linux x86-64 and the default OpenCloud service ports.
e2e-opencloud: get
	./tool/test-opencloud.sh

clean:
	$(FLUTTER) clean
	rm -rf .quantum-test
