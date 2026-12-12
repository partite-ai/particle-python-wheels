# wheels/cffi/Makefile — cross-build cffi for wasm32-wasip2.
#
# Replaces the previous pure-Python stub. Compiles _cffi_backend.c
# directly against:
#   - wasi-sdk's clang + sysroot
#   - the wasm CPython headers (Python.h + friends)
#   - libffi's headers, from wheels/libffi-wasi/out/include. libffi
#     itself is not linked in: the engine's libffi.so provides it
#
# Builds skip setuptools cross-compile (fragile) — we invoke clang
# ourselves, then assemble the wheel zip by hand.
#
#   make              # build the wheel for the newest Python
#   make PYTHON=3.14  # ... for 3.14
#   make clean        # drop sources, archives, output
#
# Outputs:
#   out/cffi-$(CFFI_VERSION)-cp3XX-cp3XX-wasi_wasm32.whl
#
# Tagged cp3XX-cp3XX, not abi3: _cffi_backend is compiled against the
# full C API (upstream doesn't support the limited API either, and
# publishes a wheel per Python version), so it's built once per Python
# version (../python.mk).

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# Pinned upstream version. CFFI's tarball lives on files.pythonhosted.
CFFI_VERSION := 2.1.1
CFFI_TARBALL := https://files.pythonhosted.org/packages/source/c/cffi/cffi-$(CFFI_VERSION).tar.gz

WASI_SDK_PATH ?= /opt/wasi-sdk
WASI_SYSROOT  := $(WASI_SDK_PATH)/share/wasi-sysroot

# Wasm CPython we cross-compile against (same one wheels/cryptography
# uses). Headers ship with the CPython build. Built by sibling
# ../cpython — order-only dep below (`| $(CPYTHON_INCLUDE_MARKER)`)
# triggers `make -C ../cpython` on a fresh checkout.
CPYTHON_DIR     := $(THIS_DIR)../cpython
include $(THIS_DIR)../python.mk

# libffi's headers — libffi-wasi assembles them (its libffi.a is unused).
LIBFFI_DIR     := $(THIS_DIR)../libffi-wasi
LIBFFI_INCLUDE := $(LIBFFI_DIR)/out/include
LIBFFI_LIB     := $(LIBFFI_DIR)/out/libffi.a

WORKDIR    ?= $(HOME)/.cache/particle/wheels-cffi/py$(PYTHON)-$(SDK_ID)
SRC_DIR    := $(WORKDIR)/cffi-$(CFFI_VERSION)
BUILD_DIR  := $(WORKDIR)/build
CACHE_DIR  := $(THIS_DIR).cache
OUT_DIR    := $(THIS_DIR)out

WHEEL      := $(OUT_DIR)/cffi-$(CFFI_VERSION)-$(WHEEL_TAG).whl
TARBALL    := $(CACHE_DIR)/cffi-$(CFFI_VERSION).tar.gz

# ---- debug symbols (DEBUG=1) --------------------------------------------
# `make DEBUG=1` adds DWARF (-g) to the compile without lowering
# optimization (-O2 stays) and never strips, so _cffi_backend.so can be
# debugged at source level (function names + line tables) in a DWARF-aware
# wasm engine. The wheel keeps its normal filename, so a DEBUG build
# OVERWRITES the release wheel in out/ — rebuild without DEBUG before the
# root `make` collects into dist/.
DEBUG ?=
DEBUG_CFLAGS := $(if $(DEBUG),-g,)
# The .o/.so rules key off source mtime, not flags, so toggling
# release<->debug would silently no-op. This stamp's mtime changes ONLY
# when the mode flips; the compile target depends on it to force a rebuild.
BUILD_MODE       := $(if $(DEBUG),debug,release)
BUILD_MODE_STAMP := $(BUILD_DIR)/.build-mode
# The FORCE rule below is a real target; defined here (above `all`) it would
# become the default goal (first non-special target wins). Pin it to `all`.
.DEFAULT_GOAL := all
.PHONY: FORCE
FORCE:
$(BUILD_MODE_STAMP): FORCE
	@mkdir -p $(dir $@)
	@[ "$$(cat $@ 2>/dev/null)" = "$(BUILD_MODE)" ] || \
	    { echo "  build mode -> $(BUILD_MODE)"; echo "$(BUILD_MODE)" > $@; }

# wasm32-wasip2 + sysroot + the wasm CPython's include dir + our libffi.
CFLAGS := --target=wasm32-wasip2 \
          --sysroot=$(WASI_SYSROOT) \
          -fPIC -fvisibility=default \
          -O2 $(DEBUG_CFLAGS) \
          -D_WASI_EMULATED_MMAN \
          -isystem $(CPYTHON_INCLUDE) \
          -I$(LIBFFI_INCLUDE) \
          -I$(SRC_DIR)/src/c \
          -I$(SRC_DIR)/src/cffi \
          -Wno-unused-function \
          -Wno-unused-variable \
          -Wno-implicit-function-declaration \
          -Wno-incompatible-pointer-types

# Link as a shared object (.so) — wasm32-wasip2 cdylib.
#
# - -lc via libc.so (shared, not static) so malloc/free etc. resolve
#   to the same heap libpython uses.
# - libwasi-emulated-mman.a supplies mmap/munmap for cffi's
#   malloc_closure.h (executable pages in cffi-speak; for us they're
#   just anonymous memory holding ffi_closure structs — the actual
#   trampolines live in the host's wasm function table). Static
#   link, not the .so — our dyld doesn't ship libwasi-emulated-mman
#   as a side module, and the static archive is small (a few KB of
#   malloc-backed anonymous-mmap emulation).
# - --unresolved-symbols=import-dynamic + --allow-undefined leave
#   libffi's functions (ffi_call, ffi_prep_cif, ...) and dlopen/dlsym/
#   dlclose/dlerror as env imports, which particle-link resolves to the
#   engine's libffi.so and libc.so. The engine's libffi refuses, at
#   ffi_prep_cif, signatures it can't call, so cffi reports them as
#   errors; it has no closures (callbacks).
#
# We also pull in clang's compiler-rt builtins for wasm32-unknown-wasip2.
# cffi's _cffi_backend processes long double (128-bit IEEE quad on this
# target) which generates __extenddftf2 / __trunctfdf2 / etc. calls that
# only compiler-rt provides. wasi-libc-shared doesn't ship them.
COMPILER_RT := $(shell $(WASI_SDK_PATH)/bin/clang --target=wasm32-wasip2 -print-runtime-dir)/libclang_rt.builtins.a

LDFLAGS := --target=wasm32-wasip2 \
           -nostdlib -nodefaultlibs \
           -Wl,--shared \
           -Wl,--no-entry \
           -Wl,--unresolved-symbols=import-dynamic \
           -Wl,--allow-undefined \
           -L$(WASI_SYSROOT)/lib/wasm32-wasip2 \
           -Wl,-l:libc.so \
           -Wl,-l:libwasi-emulated-mman.a

.PHONY: all clean
all: $(WHEEL)
	@printf '✓  cffi wheel: '
	@ls -lh $(WHEEL) | awk '{print $$5"  "$$NF}'

# ---- source fetch ----

$(TARBALL):
	@mkdir -p $(CACHE_DIR)
	curl -sL -o $@ $(CFFI_TARBALL)
	@ls -la $@

# Order-only on the tarball: when $(SRC_DIR) is restored from the
# cffi cache, we don't want a missing tarball (in the in-tree,
# uncached .cache/) to drag us through re-download + re-extract,
# which would also `rm -rf` the cached source — wiping the patched
# tree and forcing a downstream _cffi_backend.so rebuild.
$(SRC_DIR)/setup.py: | $(TARBALL)
	@mkdir -p $(WORKDIR)
	@rm -rf $(SRC_DIR)
	tar xzf $(TARBALL) -C $(WORKDIR)
	@touch $@

# ---- libffi.a + CPython built first ----

$(LIBFFI_LIB):
	$(MAKE) -C $(LIBFFI_DIR)

# CPython is built by ../cpython on demand. Phony so each invocation
# re-enters that Makefile (which has its own up-to-date check); the
# first call from a fresh checkout populates $(CPYTHON_INCLUDE) and
# subsequent ones are near-instant.
.PHONY: cpython
cpython:
	$(MAKE) -C $(CPYTHON_DIR) PYTHON=$(PYTHON)

# ---- patch the cffi sdist before compiling ----
#
# patches-cffi/file_emulator.h replaces upstream's PyFile_AsFile (which
# calls dup() to clone an fd — wasi has no fd-clone primitive). The
# replacement defines PyFile_Check as 0, making cffi's CT_IS_FILE
# branches dead code; PyFile_AsFile becomes unreachable but exists
# lexically. See the header itself for the long-form rationale.
#
# Sentinel file at $(SRC_DIR)/.particle-patched gates re-application
# so `make` re-runs the copy when our replacement header changes.
$(SRC_DIR)/.particle-patched: $(SRC_DIR)/setup.py $(THIS_DIR)patches-cffi/file_emulator.h
	cp $(THIS_DIR)patches-cffi/file_emulator.h $(SRC_DIR)/src/c/file_emulator.h
	touch $@

# ---- compile _cffi_backend.so ----
#
# cffi-2.0.0's setup.py drives setuptools — instead we invoke clang
# directly on _cffi_backend.c. The file #includes a bunch of helper
# .c via the preprocessor; we just compile one TU.

$(BUILD_DIR)/_cffi_backend.so: $(SRC_DIR)/.particle-patched $(LIBFFI_LIB) $(BUILD_MODE_STAMP) | cpython
	@mkdir -p $(BUILD_DIR)
	$(WASI_SDK_PATH)/bin/clang \
	  $(CFLAGS) \
	  -c $(SRC_DIR)/src/c/_cffi_backend.c \
	  -o $(BUILD_DIR)/_cffi_backend.o
	$(WASI_SDK_PATH)/bin/clang \
	  $(LDFLAGS) \
	  -o $@ \
	  $(BUILD_DIR)/_cffi_backend.o \
	  $(COMPILER_RT)
	@printf '✓  _cffi_backend.so: '
	@ls -lh $@ | awk '{print $$5"  "$$NF}'

# ---- assemble the wheel ----
# Wheels are zip files with package files + dist-info/{METADATA,WHEEL,RECORD}.
# We hand-assemble rather than involve `wheel pack` so we don't need
# host-side python tooling.

$(WHEEL): $(BUILD_DIR)/_cffi_backend.so $(SRC_DIR)/setup.py
	@rm -rf $(BUILD_DIR)/wheel
	@mkdir -p $(BUILD_DIR)/wheel/cffi
	@mkdir -p $(BUILD_DIR)/wheel/cffi-$(CFFI_VERSION).dist-info
	# Copy the upstream cffi Python package as-is.
	cp -r $(SRC_DIR)/src/cffi/. $(BUILD_DIR)/wheel/cffi/
	# Place our compiled _cffi_backend.so at the top of site-packages.
	cp $(BUILD_DIR)/_cffi_backend.so $(BUILD_DIR)/wheel/_cffi_backend$(EXT_SUFFIX)
	# Upstream's license file, as its own wheels ship it (PEP 639).
	@mkdir -p $(BUILD_DIR)/wheel/cffi-$(CFFI_VERSION).dist-info/licenses
	cp $(SRC_DIR)/LICENSE $(BUILD_DIR)/wheel/cffi-$(CFFI_VERSION).dist-info/licenses/LICENSE
	# Write minimal METADATA + WHEEL files (skip RECORD; cpython doesn't
	# enforce it and we don't have sha256-summing tooling here). The
	# license expression is upstream's (cffi 2.1 is MIT-0).
	printf 'Metadata-Version: 2.4\nName: cffi\nVersion: %s\nSummary: cffi cross-built for wasm32-wasip2 (links the particle runtime'"'"'s libffi)\nRequires-Python: >=3.9\nLicense-Expression: MIT-0\nLicense-File: LICENSE\nRequires-Dist: pycparser\n' "$(CFFI_VERSION)" > $(BUILD_DIR)/wheel/cffi-$(CFFI_VERSION).dist-info/METADATA
	printf 'Wheel-Version: 1.0\nGenerator: particle-wheels-cffi 0.1\nRoot-Is-Purelib: false\nTag: $(WHEEL_TAG)\n' > $(BUILD_DIR)/wheel/cffi-$(CFFI_VERSION).dist-info/WHEEL
	@mkdir -p $(OUT_DIR)
	cd $(THIS_DIR) && go run zip-wheel.go $(BUILD_DIR)/wheel $(WHEEL)

clean:
	rm -rf $(OUT_DIR) $(BUILD_DIR) $(SRC_DIR)
	@echo "kept: $(CACHE_DIR) (upstream tarball)"
