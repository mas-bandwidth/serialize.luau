# Makefile — serialize.luau (DESIGN.md, (i) THE RUNNER).
#
# Luau 0.741, pinned, the same pin as the companion Luau port (its design
# notes). To populate dist/ (gitignored), run `make dist-luau`:
#   url:    https://github.com/luau-lang/luau/releases/download/0.741/luau-ubuntu.zip
#   sha256: 134dc762ad26232af83e43f98dec03ff6030dd3a4452f9408b9d50ccea025503
#   unzip into dist/luau-0.741/ (luau, luau-analyze, luau-ast, luau-compile)
#
# make test          analyze src, every test, fuzz and bench, then run every test/*/*_test.luau
# make test T=<name> analyze, then run the files of test/<name>/ only
# make controls      the negative controls of tools/controls/controls.tsv: each
#                    deletes one refusal rule and must fail exactly its
#                    conformance-controls/<name>.expected vectors
#
# A later card adds its own targets in its own make/<card>.mk, included below,
# so no two cards edit this file.

LUAU_VERSION  := 0.741
LUAU_ZIP_URL  := https://github.com/luau-lang/luau/releases/download/$(LUAU_VERSION)/luau-ubuntu.zip
LUAU_ZIP_SHA  := 134dc762ad26232af83e43f98dec03ff6030dd3a4452f9408b9d50ccea025503
LUAU_DIST     := $(CURDIR)/dist/luau-$(LUAU_VERSION)
LUAU         ?= $(LUAU_DIST)/luau
LUAU_ANALYZE ?= $(LUAU_DIST)/luau-analyze
export LUAU LUAU_ANALYZE

# The corpus pin, once: STANDARD.md, IMPLEMENTING.md, conformance/ and
# conformance-controls/ are mas-bandwidth/serialize's at this full commit sha
# (or released tag); this one is format 2.1, library release v2.3.0
# (DESIGN.md, "The vendored standard"). ci.yml and
# nightly-conformance.yml read it here; make check-ci ties DESIGN.md to it.
SERIALIZE_REF := 0ecb1471b012cd55120243ea31bb47b68393d73c

GO ?= go
LUAURUN := build/luaurun
ANALYZE_UNIT := build/analyze

.PHONY: all dist-luau toolchain-luau analyze test controls clean
all: test

# dist-luau fetches the pinned release and REFUSES any archive whose sha256 is
# not the pin's: the archive is checked before it is unpacked, so a wrong
# download never reaches dist/.
dist-luau:
	@mkdir -p $(LUAU_DIST) build/dist-luau
	@curl -fsSL -o build/dist-luau/luau-ubuntu.zip $(LUAU_ZIP_URL)
	@got=$$(sha256sum build/dist-luau/luau-ubuntu.zip | cut -d' ' -f1); \
	if [ "$$got" != "$(LUAU_ZIP_SHA)" ]; then \
		echo "dist-luau REFUSES: luau-ubuntu.zip sha256 $$got is not the pin $(LUAU_ZIP_SHA)"; \
		rm -f build/dist-luau/luau-ubuntu.zip; exit 1; fi
	@unzip -o -q build/dist-luau/luau-ubuntu.zip -d $(LUAU_DIST)
	@chmod +x $(LUAU_DIST)/luau $(LUAU_DIST)/luau-analyze $(LUAU_DIST)/luau-ast $(LUAU_DIST)/luau-compile
	@echo "dist-luau: luau $(LUAU_VERSION) at $(LUAU_DIST) sha256 $(LUAU_ZIP_SHA)"

# toolchain-luau refuses, by name, a pin that does not resolve: $(LUAU) and
# $(LUAU_ANALYZE) must both be executables (a path, or a name on PATH).
toolchain-luau:
	@for pin in LUAU=$(LUAU) LUAU_ANALYZE=$(LUAU_ANALYZE); do \
		name=$${pin%%=*}; path=$${pin#*=}; \
		if ! command -v "$$path" >/dev/null 2>&1; then \
			echo "toolchain-luau REFUSES: $$name=$$path does not resolve; run make dist-luau (or set $$name)"; exit 1; fi; \
	done

$(LUAURUN): tools/luaurun/main.go tools/luaurun/go.mod
	@mkdir -p build
	cd tools/luaurun && $(GO) build -o ../../$(LUAURUN) .

# analyze runs pinned luau-analyze over every src file (all are --!strict),
# every test file, the fuzz driver and the bench. Each test/<name>/ is analyzed
# in a unit copy laid out as tools/luaurun lays out its run:
# build/analyze/<name>/src/ holds src/*.luau, the .luau files of test/<name>/,
# inputs.luau and control.luau, and test/<name>/plant/ files sit one level
# above it, so literal require("./...") paths resolve as they do at run time.
# The fuzz driver gets the same kind of unit under build/analyze/fuzz/.
# Luau 0.741's --formatter=gnu is the diagnostic contract: a clean tree prints
# nothing and exits 0. LocalUnused is a diagnostic that still exits 0, so a
# nonempty log is a refusal. The log is printed either way, and a nonzero
# status is preserved.
analyze: toolchain-luau
	@mkdir -p build
	@rm -rf $(ANALYZE_UNIT) build/analyze.files
	@for dir in test/*/; do \
		name=$$(basename $$dir); unit=$(ANALYZE_UNIT)/$$name/src; \
		mkdir -p $$unit || exit 1; \
		cp src/*.luau $$dir*.luau $$unit/ || exit 1; \
		printf 'local inputs: { [string]: string } = {}\nreturn inputs\n' >$$unit/inputs.luau; \
		printf 'return { name = "", expected = "" }\n' >$$unit/control.luau; \
		for f in $$dir*.luau; do echo $$unit/$$(basename $$f) >>build/analyze.files; done; \
		for f in $$(ls $$dir/plant/*.luau 2>/dev/null); do \
			cp $$f $(ANALYZE_UNIT)/$$name/ || exit 1; \
			echo $(ANALYZE_UNIT)/$$name/$$(basename $$f) >>build/analyze.files; done; \
	done
	@mkdir -p $(ANALYZE_UNIT)/fuzz/src
	@cp src/*.luau fuzz/*.luau $(ANALYZE_UNIT)/fuzz/src/
	@printf 'return ""\n' >$(ANALYZE_UNIT)/fuzz/src/inputs.luau
	@for f in fuzz/*.luau; do echo $(ANALYZE_UNIT)/fuzz/src/$$(basename $$f) >>build/analyze.files; done
	@status=0; $(LUAU_ANALYZE) --formatter=gnu src/*.luau bench/*.luau $$(cat build/analyze.files) >build/analyze.log 2>&1 || status=$$?; \
	cat build/analyze.log; \
	if [ $$status -ne 0 ]; then exit $$status; fi; \
	if [ -s build/analyze.log ]; then \
		echo "analyze REFUSES: luau-analyze --formatter=gnu wrote diagnostics and exited $$status"; \
		exit 1; \
	fi

# test: the analyzer first, then the runner over test/$(T)/ (or every test
# directory). A missing or empty test/<name>/ fails, naming it: never a skip.
test: analyze $(LUAURUN)
	@./$(LUAURUN) -root $(CURDIR) $(T)

# controls runs every negative control (STANDARD.md, "A gate nobody has seen go
# red"); a control that fails more or fewer vectors than its list is red.
controls: toolchain-luau $(LUAURUN)
	@./$(LUAURUN) -root $(CURDIR) -controls

clean:
	rm -rf build

-include make/*.mk
