.PHONY: test race lint fmt ci-check ci-test

test:
	@failed=""; \
	for dir in */; do \
		repo="$${dir%/}"; \
		[ -f "$$repo/Makefile" ] || continue; \
		echo "=== [$$repo] make test ==="; \
		$(MAKE) -C "$$repo" test || failed="$$failed $$repo"; \
	done; \
	[ -z "$$failed" ] || { echo ""; echo "FAILED (test):$$failed"; exit 1; }; \
	echo ""; echo "OK (test): all repos passed"

race:
	@failed=""; \
	for dir in */; do \
		repo="$${dir%/}"; \
		[ -f "$$repo/Makefile" ] || continue; \
		echo "=== [$$repo] make race ==="; \
		$(MAKE) -C "$$repo" race || failed="$$failed $$repo"; \
	done; \
	[ -z "$$failed" ] || { echo ""; echo "FAILED (race):$$failed"; exit 1; }; \
	echo ""; echo "OK (race): all repos passed"

lint:
	@failed=""; \
	for dir in */; do \
		repo="$${dir%/}"; \
		[ -f "$$repo/Makefile" ] || continue; \
		echo "=== [$$repo] make lint ==="; \
		$(MAKE) -C "$$repo" lint || failed="$$failed $$repo"; \
	done; \
	[ -z "$$failed" ] || { echo ""; echo "FAILED (lint):$$failed"; exit 1; }; \
	echo ""; echo "OK (lint): all repos passed"

fmt:
	@failed=""; \
	for dir in */; do \
		repo="$${dir%/}"; \
		[ -f "$$repo/Makefile" ] || continue; \
		echo "=== [$$repo] make fmt ==="; \
		$(MAKE) -C "$$repo" fmt || failed="$$failed $$repo"; \
	done; \
	[ -z "$$failed" ] || { echo ""; echo "FAILED (fmt):$$failed"; exit 1; }; \
	echo ""; echo "OK (fmt): all repos passed"

ci-check:
	@failed=""; \
	for dir in */; do \
		repo="$${dir%/}"; \
		[ -f "$$repo/Makefile" ] || continue; \
		echo "=== [$$repo] make ci-check ==="; \
		$(MAKE) -C "$$repo" ci-check || failed="$$failed $$repo"; \
	done; \
	[ -z "$$failed" ] || { echo ""; echo "FAILED (ci-check):$$failed"; exit 1; }; \
	echo ""; echo "OK (ci-check): all repos passed"

ci-test:
	@failed=""; \
	for dir in */; do \
		repo="$${dir%/}"; \
		[ -f "$$repo/Makefile" ] || continue; \
		echo "=== [$$repo] make ci-test ==="; \
		$(MAKE) -C "$$repo" ci-test || failed="$$failed $$repo"; \
	done; \
	[ -z "$$failed" ] || { echo ""; echo "FAILED (ci-test):$$failed"; exit 1; }; \
	echo ""; echo "OK (ci-test): all repos passed"
