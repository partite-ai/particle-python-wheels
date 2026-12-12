# pandas/Makefile — pandas wheel for wasm32-wasip2.
#
# Produces:
#   out/pandas-$(PANDAS_VERSION)-cp3XX-cp3XX-wasi_wasm32.whl
#
# pandas 3.0 is meson-python (like NumPy 2.x), so this reuses the same
# wasm cross machinery as ../numpy almost verbatim: a meson cross-file,
# the --start-group-stripping clang wrapper, -fuse-ld=lld, import-dynamic
# linking, the _PYTHON_SYSCONFIGDATA_NAME trick, the -D__EMSCRIPTEN__=1
# masquerade, and -msimd128. See ../numpy/Makefile for the full rationale
# behind each.
#
# THE key difference from duckdb-python: pandas compiles against NumPy's
# C API (Cython `cimport numpy` + numpy/arrayobject.h). So unlike duckdb
# (where numpy is runtime-optional), pandas NEEDS numpy headers at BUILD
# time. pandas' meson runs `import numpy; numpy.get_include()` on the
# build python, so we install a HOST numpy==$(NUMPY_HOST_VERSION) into the toolchain venv
# for that and for its .pxd files. Its C headers are NOT arch-independent:
# _numpyconfig.h records the host's type sizes (NPY_SIZEOF_LONG 8 on a
# 64-bit host; 4 on wasm32), and pandas compiled against them reads every
# npy_int64 as a 4-byte long and fails at import ("Buffer dtype
# mismatch, expected 'const int64_t' but got 'long long'"). So the host
# numpy's include directory is replaced with the wasm numpy wheel's
# (../numpy), the one pandas runs against.
#
# Tagged cp3XX-cp3XX (Cython extensions use CPython internals; per-minor),
# so it's built once per Python version (../python.mk; PYTHON=3.14 for 3.14).
#
#   make toolchain   host venv (meson/cython/numpy/versioneer/...)
#   make configure   meson setup only (cheap; validates the cross-file)
#   make wheel       full build + retag
#   make all         toolchain → wheel
#   make clean       wipe $(WORKDIR) + out/ (keeps .cache/)
#
# Prerequisites: the wasm CPython from ../cpython, and the wasm NumPy
# wheel from ../numpy (built here if missing), for its headers.

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# ---- versions / sources --------------------------------------------------

PANDAS_VERSION := 3.1.2
PANDAS_SDIST_URL := https://files.pythonhosted.org/packages/source/p/pandas/pandas-$(PANDAS_VERSION).tar.gz

# Host build tooling. pandas pyproject: meson-python>=0.19.0,<1,
# meson>=1.2.3,<2, Cython>3.1.0,<4, numpy>=2.0.0,!=2.5.0, versioneer[toml].
# NumPy pinned to the ../numpy version so the build-time headers match
# the wasi numpy wheel we ship.
MESON_PYTHON_VERSION := 0.22.1
MESON_VERSION        := 1.12.1
CYTHON_VERSION       := 3.3.2
NINJA_VERSION        := 1.11.1.1
BUILD_VERSION        := 1.2.2
NUMPY_HOST_VERSION   := 2.5.5

# ---- build parallelism (see ../duckdb/Makefile for the full rationale) ---
NPROC    := $(shell nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2)
MEM_GB   := $(shell awk '/MemTotal/ {printf "%d", $$2/1024/1024}' /proc/meminfo 2>/dev/null || sysctl -n hw.memsize 2>/dev/null | awk '{printf "%d", $$1/1024/1024/1024}' || echo 2)
MEM_JOBS := $(shell echo $$(( $(MEM_GB) / 2 )) )
MEM_JOBS := $(shell echo $$(( $(MEM_JOBS) < 1 ? 1 : $(MEM_JOBS) )) )
JOBS     ?= $(shell echo $$(( $(NPROC) < $(MEM_JOBS) ? $(NPROC) : $(MEM_JOBS) )) )

# ---- paths ---------------------------------------------------------------

WASI_SDK_PATH       ?= /opt/wasi-sdk
WASI_SYSROOT        := $(WASI_SDK_PATH)/share/wasi-sysroot
WASI_SYSROOT_SHARED := $(WASI_SYSROOT)/lib/wasm32-wasip2

CPYTHON_DIR      := $(THIS_DIR)../cpython
include $(THIS_DIR)../python.mk

WORKDIR       ?= $(HOME)/.cache/particle/wheels-pandas/py$(PYTHON)-$(SDK_ID)
TOOLCHAIN_DIR := $(WORKDIR)/toolchain
BUILD_DIR     := $(WORKDIR)/build
CACHE_DIR     := $(THIS_DIR).cache
OUT_DIR       := $(THIS_DIR)out

HOST_PYVENV := $(TOOLCHAIN_DIR)/pyvenv
HOST_PYTHON := $(HOST_PYVENV)/bin/python

PANDAS_TARBALL := $(CACHE_DIR)/pandas-$(PANDAS_VERSION).tar.gz
PANDAS_SRC     := $(BUILD_DIR)/src/pandas-$(PANDAS_VERSION)
MESON_BUILD    := $(BUILD_DIR)/meson-build
MP_BUILD       := $(BUILD_DIR)/mp-build
CROSSFILE      := $(BUILD_DIR)/wasm32-wasip2-cross.ini
PANDAS_PATCHES := $(wildcard $(THIS_DIR)patches-pandas/*.patch)
# clang wrappers stripping GNU-ld --start-group/--end-group (wasm-ld
# rejects them); see ../numpy/Makefile.
CC_WRAP  := $(BUILD_DIR)/wasi-cc
CXX_WRAP := $(BUILD_DIR)/wasi-cxx

WHEEL := $(OUT_DIR)/pandas-$(PANDAS_VERSION)-$(WHEEL_TAG).whl

# ---- debug symbols (DEBUG=1) --------------------------------------------
# `make DEBUG=1` adds DWARF (-g) to the meson compile without lowering
# optimization and never strips, so the modules can be debugged at source
# level in a DWARF-aware wasm engine. -g is appended to the cross-file's
# c_args/cpp_args. The cross-file is regenerated when the mode flips (via the
# build-mode stamp below), and the existing "cross-file newer than MP_BUILD
# -> wipe + clean setup" rule (see the wheel target) then forces a clean
# rebuild that actually picks up -g. The wheel keeps its normal filename, so
# a DEBUG build OVERWRITES the release wheel in out/ — rebuild without DEBUG
# before the root `make` collects into dist/.
COMMA := ,
DEBUG ?=
DEBUG_MESON_CARG := $(if $(DEBUG),$(COMMA) '-g',)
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

# ---- compile / link flags (embedded into the cross-file) -----------------
# Mirrors ../numpy: target + -msimd128 (baseline wasm SIMD, no relaxed) +
# emscripten masquerade + wasi-libc emulation defs + target python include.
PANDAS_C_ARGS := '--target=wasm32-wasip2', '-msimd128', '-D__EMSCRIPTEN__=1', '-DNPY_NO_SIGNAL', '-D_WASI_EMULATED_SIGNAL', '-D_WASI_EMULATED_MMAN', '-D_WASI_EMULATED_PROCESS_CLOCKS', '-D_WASI_EMULATED_GETPID', '-fPIC', '-I$(CPYTHON_INCLUDE)' $(DEBUG_MESON_CARG)

# import-dynamic: Python C API + libc + emulated-* symbols resolved at
# .so-load by the embedding. Don't link shared libc.so (breaks meson check
# executables). -fuse-ld=lld → wasm-ld (core modules; meson can classify it).
PANDAS_LINK_ARGS := '--target=wasm32-wasip2', '-fuse-ld=lld', '-Wl,--unresolved-symbols=import-dynamic', '-Wl,--allow-undefined'

# C++: wasm exception handling (-fwasm-exceptions; the standard proposal,
# not LLVM's legacy encoding), linked against the C++ runtime the particle
# Python runtime provides: wasi-sdk's exceptions build of libc++,
# libc++abi and libunwind, as shared libraries (eh/). A C++ exception then
# propagates and is caught as C++ intends, across modules too, since every
# module shares the runtime's one exception tag. -nostdlib++ and the
# explicit -l: names keep the driver from picking the static archives or
# the no-exceptions runtime. libunwind is named because the exception tag
# and landing-pad context live there, and the driver doesn't link it.
PANDAS_CPP_ARGS := $(PANDAS_C_ARGS), '-fwasm-exceptions', '-mllvm', '-wasm-use-legacy-eh=false'
PANDAS_CPP_LINK_ARGS := $(PANDAS_LINK_ARGS), '-fwasm-exceptions', '-nostdlib++', '-L$(WASI_SYSROOT_SHARED)/eh', '-l:libc++.so', '-l:libc++abi.so', '-l:libunwind.so'

# ---- phony entry points --------------------------------------------------

.PHONY: all toolchain configure wheel clean cpython check-host-deps

all: wheel

check-host-deps:
	@command -v curl >/dev/null || { echo "ERROR: curl not on PATH"; exit 1; }
	@command -v tar  >/dev/null || { echo "ERROR: tar not on PATH";  exit 1; }
	@command -v patch >/dev/null || { echo "ERROR: patch not on PATH"; exit 1; }
	@command -v uv   >/dev/null || { echo "ERROR: uv not on PATH (host venv)"; exit 1; }
	@test -d $(WASI_SDK_PATH) || { echo "ERROR: WASI_SDK_PATH=$(WASI_SDK_PATH) missing"; exit 1; }

cpython:
	$(MAKE) -C $(CPYTHON_DIR) PYTHON=$(PYTHON)

# =============================================================================
# Stage 1: host toolchain venv
# =============================================================================

toolchain: $(HOST_PYTHON)

$(HOST_PYTHON): | check-host-deps cpython
	@mkdir -p $(TOOLCHAIN_DIR)
	uv venv --python $(BUILD_PYTHON) $(HOST_PYVENV)
	uv pip install --python $(HOST_PYTHON) \
	  'meson-python==$(MESON_PYTHON_VERSION)' \
	  'meson==$(MESON_VERSION)' \
	  'cython==$(CYTHON_VERSION)' \
	  'ninja==$(NINJA_VERSION)' \
	  'build==$(BUILD_VERSION)' \
	  'numpy==$(NUMPY_HOST_VERSION)' \
	  'versioneer[toml]' \
	  patchelf \
	  wheel
	@# numpy is installed for its BUILD-TIME headers + .pxd files only
	@# (pandas runs `import numpy; numpy.get_include()`); it is never
	@# linked into the wasm output. patchelf: meson-python Linux build dep,
	@# never run on the wasm .so (not ELF → skipped).

# =============================================================================
# Stage 2: source fetch + extract + patch + cross-file
# =============================================================================

$(PANDAS_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(PANDAS_SDIST_URL)
	mv $@.tmp $@

$(PANDAS_SRC)/pyproject.toml: $(PANDAS_TARBALL)
	@mkdir -p $(BUILD_DIR)/src
	rm -rf $(PANDAS_SRC)
	tar -xzf $(PANDAS_TARBALL) -C $(BUILD_DIR)/src
	touch $@

# patches-pandas/ is empty for now (none needed at 3.1.2). Sentinel keeps
# the mechanism ready for any wasi porting patch a future bump needs.
$(BUILD_DIR)/.patched: $(PANDAS_SRC)/pyproject.toml $(PANDAS_PATCHES)
	@for p in $(PANDAS_PATCHES); do \
	    echo "  applying $$p"; \
	    (cd $(PANDAS_SRC) && patch -p1 --no-backup-if-mismatch < $$p) || exit 1; \
	done
	touch $@

# The wasm numpy's C headers, in place of the host numpy's (see the top).
NUMPY_WHEEL         := $(THIS_DIR)../numpy/out/numpy-$(NUMPY_HOST_VERSION)-$(WHEEL_TAG).whl
NUMPY_WASM_HEADERS  := $(TOOLCHAIN_DIR)/.numpy-wasm-headers

$(NUMPY_WHEEL):
	$(MAKE) -C $(THIS_DIR)../numpy PYTHON=$(PYTHON)

$(NUMPY_WASM_HEADERS): $(HOST_PYTHON) $(NUMPY_WHEEL)
	inc=$$($(HOST_PYTHON) -c 'import numpy; print(numpy.get_include())') && \
	  rm -rf "$$inc" $(TOOLCHAIN_DIR)/numpy-wasm && \
	  mkdir -p $(TOOLCHAIN_DIR)/numpy-wasm && \
	  unzip -q $(NUMPY_WHEEL) 'numpy/_core/include/*' -d $(TOOLCHAIN_DIR)/numpy-wasm && \
	  mv $(TOOLCHAIN_DIR)/numpy-wasm/numpy/_core/include "$$inc" && \
	  rm -rf $(TOOLCHAIN_DIR)/numpy-wasm && \
	  grep -q 'NPY_SIZEOF_LONG 4' "$$inc/numpy/_numpyconfig.h"
	touch $@

# Meson cross-file (+ clang wrappers). Identical shape to ../numpy.
$(CROSSFILE): $(HOST_PYTHON) $(NUMPY_WASM_HEADERS) $(BUILD_MODE_STAMP) $(THIS_DIR)Makefile $(THIS_DIR)../python.mk | $(BUILD_DIR)/.patched
	@mkdir -p $(BUILD_DIR)
	@printf '%s\n' \
	  '#!/usr/bin/env bash' \
	  'out=()' \
	  'for a in "$$@"; do' \
	  '  case "$$a" in -Wl,--start-group|-Wl,--end-group|--start-group|--end-group) continue;; esac' \
	  '  out+=("$$a")' \
	  'done' \
	  'exec $(WASI_SDK_PATH)/bin/clang "$${out[@]}"' \
	  > $(CC_WRAP)
	@sed 's#bin/clang "#bin/clang++ "#' $(CC_WRAP) > $(CXX_WRAP)
	@chmod +x $(CC_WRAP) $(CXX_WRAP)
	@printf '%s\n' \
	  '[binaries]' \
	  "c = '$(CC_WRAP)'" \
	  "cpp = '$(CXX_WRAP)'" \
	  "ar = '$(WASI_SDK_PATH)/bin/llvm-ar'" \
	  "ranlib = '$(WASI_SDK_PATH)/bin/llvm-ranlib'" \
	  "strip = '$(WASI_SDK_PATH)/bin/llvm-strip'" \
	  "python = '$(HOST_PYTHON)'" \
	  '' \
	  '[host_machine]' \
	  "system = 'emscripten'" \
	  "cpu_family = 'wasm32'" \
	  "cpu = 'wasm'" \
	  "endian = 'little'" \
	  '' \
	  '[properties]' \
	  'needs_exe_wrapper = true' \
	  'skip_sanity_check = true' \
	  "longdouble_format = 'IEEE_QUAD_LE'" \
	  '' \
	  '[built-in options]' \
	  "c_args = [$(PANDAS_C_ARGS)]" \
	  "cpp_args = [$(PANDAS_CPP_ARGS)]" \
	  "c_link_args = [$(PANDAS_LINK_ARGS)]" \
	  "cpp_link_args = [$(PANDAS_CPP_LINK_ARGS)]" \
	  > $(CROSSFILE)
	@echo "✓  cross-file: $(CROSSFILE)"

# =============================================================================
# Stage 3: meson configure (cheap validation gate)
# =============================================================================
# pandas uses the venv's stock meson (its build-system requires meson<2);
# unlike numpy it does NOT vendor meson, so no 'features' module concern.

configure: $(MESON_BUILD)/build.ninja

$(MESON_BUILD)/build.ninja: $(CROSSFILE) | cpython
	rm -rf $(MESON_BUILD)
	cd $(PANDAS_SRC) && \
	  PATH=$(HOST_PYVENV)/bin:$$PATH \
	  _PYTHON_SYSCONFIGDATA_NAME=$(CPYTHON_SYSCONFIG_NAME) \
	  PYTHONPATH=$(CPYTHON_SYSCONFIG_DIR) \
	  $(HOST_PYVENV)/bin/meson setup $(MESON_BUILD) \
	    --cross-file=$(CROSSFILE)
	@echo "✓  meson configured: $(MESON_BUILD)"

# =============================================================================
# Stage 4: full wheel build (meson-python) + retag
# =============================================================================

wheel: $(WHEEL)

$(WHEEL): $(CROSSFILE) | cpython
	@mkdir -p $(BUILD_DIR)/dist $(OUT_DIR)
	@# Wipe the persistent build dir if the cross-file changed — meson reads
	@# cross-file [built-in options] only at first setup (see ../numpy).
	@if [ -f $(MP_BUILD)/build.ninja ] && [ $(CROSSFILE) -nt $(MP_BUILD)/build.ninja ]; then \
	   echo "  cross-file changed → clean meson setup (wiping $(MP_BUILD))"; \
	   rm -rf $(MP_BUILD); \
	 fi
	@echo "  building pandas with JOBS=$(JOBS) (nproc=$(NPROC), mem=$(MEM_GB)GB)"
	cd $(PANDAS_SRC) && \
	  PATH=$(HOST_PYVENV)/bin:$$PATH \
	  _PYTHON_SYSCONFIGDATA_NAME=$(CPYTHON_SYSCONFIG_NAME) \
	  PYTHONPATH=$(CPYTHON_SYSCONFIG_DIR) \
	  $(HOST_PYTHON) -m build --wheel --no-isolation \
	    --outdir $(BUILD_DIR)/dist \
	    -C build-dir=$(MP_BUILD) \
	    -C setup-args=--cross-file=$(CROSSFILE) \
	    -C compile-args=-j$(JOBS) \
	    .
	@# meson-python tags with the host platform; retag to wasi_wasm32.
	$(HOST_PYTHON) -m wheel tags --platform-tag wasi_wasm32 --remove \
	  $(BUILD_DIR)/dist/pandas-$(PANDAS_VERSION)-$(PY_TAG)-$(PY_TAG)-*.whl
	cp $(BUILD_DIR)/dist/pandas-$(PANDAS_VERSION)-$(WHEEL_TAG).whl $(WHEEL)
	@printf '✓  pandas wheel: '; ls -lh $(WHEEL) | awk '{print $$5"  "$$NF}'

# =============================================================================
# clean
# =============================================================================

clean:
	rm -rf $(WORKDIR) $(OUT_DIR)
	@echo "kept: $(CACHE_DIR) (tarballs, keyed on upstream version)"
