# duckdb-python/Makefile — DuckDB Python wheel for wasm32-wasip2.
#
# Phase 2 of the DuckDB port (phase 1 = ../duckdb, the core static lib).
# Produces:
#
#   out/duckdb-$(DUCKDB_PYTHON_VERSION)-cp314-abi3-wasi_wasm32.whl
#
# Build model (from upstream duckdb/duckdb-python, scikit-build-core +
# CMake + nanobind):
#
#   * The binding's CMake does `add_subdirectory(${DUCKDB_SOURCE_PATH})`
#     to BUILD DUCKDB CORE FROM SOURCE as part of the binding build —
#     there is no prebuilt-libduckdb_static.a shortcut. So this build
#     reconfigures + recompiles core (this time with a handful of
#     extensions ON), then compiles the nanobind binding on top.
#     => ../duckdb/out/libduckdb_static.a is NOT reused here; phase 1's
#        value was proving core compiles on wasi + producing the three
#        porting patches, which this build reuses via ../duckdb/patches-duckdb.
#
#   * The binding needs numpy's C headers at compile time (one TU,
#     numpy_array.cpp, calls PyArray_Empty); numpy itself stays optional
#     at runtime. The headers come from our wasm numpy wheel (../numpy):
#     the host numpy's would record the host's type sizes (8-byte long).
#     pandas/pyarrow are touched only at runtime through the C API.
#
# Tagged abi3: since 2.0 the binding is nanobind built against CPython's
# stable ABI (Py_LIMITED_API 3.12), as upstream ships it for 3.12+. So,
# like ../cryptography, it's built once, against the oldest Python
# (ABI3_WHEEL, ../python.mk), and loads on every version.
#
#   make toolchain   host venv (nanobind) + cmake into .toolchain/
#   make configure   CMake configure only (cheap; validates cross-config)
#   make wheel       full build + wheel assembly
#   make all         toolchain → wheel
#   make clean       wipe $(WORKDIR) + out/ (keeps .cache/)
#
# Prerequisite: the wasm CPython from ../cpython (libpython + headers). The `cpython` phony recurses into ../cpython on demand.
#
# NOTE on machine load: this rebuilds DuckDB core + extensions + the
# nanobind binding. The binding TUs are template-heavy (GBs each).
# Build parallelism is capped exactly like ../duckdb (explicit JOBS
# derived from cores AND memory) — never a bare `--parallel`.

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# ---- versions / sources --------------------------------------------------

# duckdb-python and duckdb core are released in lockstep; keep these equal.
DUCKDB_VERSION        := 2.0.1
DUCKDB_PYTHON_VERSION := 2.0.1

DUCKDB_PYTHON_TARBALL_URL := https://github.com/duckdb/duckdb-python/archive/refs/tags/v$(DUCKDB_PYTHON_VERSION).tar.gz
# Core source for external/duckdb. Same tarball the sibling ../duckdb
# subdir builds; we reuse its cached download + its porting patches.
DUCKDB_TARBALL_URL := https://github.com/duckdb/duckdb/archive/refs/tags/v$(DUCKDB_VERSION).tar.gz

# nanobind: the binding's C++ <-> Python layer since duckdb-python 2.0
# (its pyproject requires nanobind>=3.0).
NANOBIND_VERSION := 3.1.0
CMAKE_VERSION    := 3.30.5
# binaryen's wasm-opt: post-link `-Oz` size pass on the finished module (stage 4),
# ~20-25% smaller. It reads the module's target_features section, so no explicit
# --enable flags are needed, and it preserves dylink.0 + the PyInit/EH machinery.
BINARYEN_VERSION := 130

# DuckDB extensions statically compiled into the wheel (no runtime
# download — they're linked into _duckdb.so and registered at startup).
# core's extension_build_tools.cmake reads BUILD_EXTENSIONS: a name with a
# .github/config/extensions/<name>.cmake is OUT-OF-TREE (fetched at a
# pinned ref, or from a local dir via env DUCKDB_<NAME>_DIRECTORY); else
# it's IN-TREE (built from external/duckdb/extension/<name>).
#   core_functions  date/string/math scalar+aggregate funcs (required)   [in-tree]
#   parquet         read/write parquet                                   [in-tree]
#   json            json scalar funcs + read_json                        [in-tree]
#   inet            INET/IP address types + functions (no network)       [out-of-tree, 0 deps]
#   excel           read/write xlsx                                       [out-of-tree, +expat/zlib/minizip-ng]
#   httpfs          remote read over http(s) via wasi:http (NOT curl)     [out-of-tree, patched: see patches-httpfs/]
#
# icu is omitted for size: it's the heaviest extension (much code + the multi-MB
# icudt66 data blob in DATA), and costs timezone-aware / collation / Unicode-aware
# ops. To restore it, add `icu` back here and drop -DSKIP_EXTENSIONS=icu (2.0's
# base extension config adds icu unless skipped; it implements ICU's
# collation and calendars itself, so no ICU porting patches are needed).
BUILD_EXTENSIONS := core_functions;parquet;json;inet;excel;httpfs

# Out-of-tree extension sources. Pinned to the refs in v2.0.1's
# .github/config/extensions/<name>.cmake. We pre-fetch the GitHub archive
# tarball and point DuckDB at it via the DUCKDB_<NAME>_DIRECTORY env
# override, avoiding a git fetch during CMake configure (and the git
# dependency it implies). That override also skips core's APPLY_PATCHES
# step, so we apply core's .github/patches/extensions/<name>/ ourselves
# (EXT_UPSTREAM_PATCH below).
INET_REF         := fe7f60bb60245197680fb07ecd1629a1dc3d91c8
INET_TARBALL_URL := https://github.com/duckdb/duckdb-inet/archive/$(INET_REF).tar.gz
EXCEL_REF        := 81bb84b115b97cc4edec4827714cac80da0127e1
EXCEL_TARBALL_URL := https://github.com/duckdb/duckdb-excel/archive/$(EXCEL_REF).tar.gz
HTTPFS_REF       := f71cfdb4bff85b9e15b1f3b842d9aa395aff0167
HTTPFS_TARBALL_URL := https://github.com/duckdb/duckdb-httpfs/archive/$(HTTPFS_REF).tar.gz

# httpfs needs source patching (curl/openssl → wasi:http transport) + our
# wasi:http client sources, so it gets a prepare step (patch + copy-in)
# beyond the plain tarball→DIRECTORY override the other out-of-tree exts use.
HTTPFS_PATCHES := $(wildcard $(THIS_DIR)patches-httpfs/*.patch)
# Patches to duckdb-python itself (its CMake), applied after extraction.
DPY_PATCHES    := $(wildcard $(THIS_DIR)patches-dpy/*.patch)
WASI_HTTP_DIR  := $(THIS_DIR)../duckdb-httpfs-wasi

# excel's CMake does find_package(EXPAT/ZLIB/minizip-ng). We cross-build
# expat + minizip-ng for wasi into a private prefix and reuse cpython's
# zlib (libz.a + zlib.h), then hand excel that prefix via CMAKE_PREFIX_PATH
# + ZLIB_ROOT. minizip-ng is built zlib-only (no bzip2/lzma/zstd/openssl).
EXPAT_VERSION    := 2.6.4
EXPAT_URL        := https://github.com/libexpat/libexpat/releases/download/R_2_6_4/expat-$(EXPAT_VERSION).tar.gz
MINIZIP_VERSION  := 4.0.7
MINIZIP_URL      := https://github.com/zlib-ng/minizip-ng/archive/refs/tags/$(MINIZIP_VERSION).tar.gz

# ---- build parallelism (see ../duckdb/Makefile for the full rationale) ---
# Never a bare `--parallel`: with the Unix Makefiles generator that is
# `make -j` unbounded and OOMs. The binding's TUs are even more memory-hungry
# than core's, so the memory cap matters more here.
NPROC    := $(shell nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2)
MEM_GB   := $(shell awk '/MemTotal/ {printf "%d", $$2/1024/1024}' /proc/meminfo 2>/dev/null || sysctl -n hw.memsize 2>/dev/null | awk '{printf "%d", $$1/1024/1024/1024}' || echo 2)
MEM_JOBS := $(shell echo $$(( $(MEM_GB) / 2 )) )
MEM_JOBS := $(shell echo $$(( $(MEM_JOBS) < 1 ? 1 : $(MEM_JOBS) )) )
JOBS     ?= $(shell echo $$(( $(NPROC) < $(MEM_JOBS) ? $(NPROC) : $(MEM_JOBS) )) )

# ---- paths ---------------------------------------------------------------

WASI_SDK_PATH       ?= /opt/wasi-sdk
WASI_SYSROOT        := $(WASI_SDK_PATH)/share/wasi-sysroot
WASI_SYSROOT_SHARED := $(WASI_SYSROOT)/lib/wasm32-wasip2

# wasi-sdk's exceptions C++ runtime (libc++/libc++abi/libunwind), as PIC
# shared libraries (wasi-sdk 35+). The particle Python runtime provides
# these; the module links against them rather than carrying its own copy.
CXX_EH_LIBDIR       := $(WASI_SYSROOT_SHARED)/eh

# The wasm CPython (built by ../cpython; paths in ../python.mk).
CPYTHON_DIR      := $(THIS_DIR)../cpython
ABI3_WHEEL       := 1
include $(THIS_DIR)../python.mk

# The module is _duckdb.abi3.so in a cp3XX-abi3 wheel (cp3XX = the
# ABI3_PYTHON floor, like ../cryptography).
DPY_MODULE    := _duckdb.abi3.so
DPY_WHEEL_TAG := $(PY_TAG)-abi3-wasi_wasm32

# Cross-compiling against the wasm CPython with CMake's FindPython (which
# the binding's CMakeLists uses, for nanobind):
#
#  1. Python_EXECUTABLE is the HOST interpreter of the same version (the
#     native build ../cpython makes), run with _PYTHON_SYSCONFIGDATA_NAME +
#     PYTHONPATH pointing at the TARGET's cross-built sysconfigdata, so the
#     config vars it reports are the wasm ones. (Pyodide does the same.)
#  2. Python_INCLUDE_DIR / Python_NumPy_INCLUDE_DIR are given explicitly:
#     the interpreter's own answers are host paths (sysconfig scheme paths
#     and the host numpy), whose pyport.h / _numpyconfig.h are wrong for
#     wasm32 ("LONG_BIT definition appears wrong for platform").
#  3. Python_SOSABI=abi3 and SKBUILD_SABI_COMPONENT=Development.SABIModule
#     (what scikit-build-core passes for py-api=cp312) make the binding
#     build against the stable ABI.
# (CPYTHON_SYSCONFIG_DIR / CPYTHON_SYSCONFIG_NAME come from ../python.mk.)

# Sibling phase-1 subdir — we reuse its tarball cache + porting patches.
CORE_DIR     := $(THIS_DIR)../duckdb
CORE_PATCHES := $(wildcard $(CORE_DIR)/patches-duckdb/*.patch)

# Heavy trees under $HOME (virtiofs blocks utime during CMake builds);
# .cache + out stay in-tree.
WORKDIR       ?= $(HOME)/.cache/particle/wheels-duckdb-python/py$(PYTHON)-$(SDK_ID)
TOOLCHAIN_DIR := $(WORKDIR)/toolchain

# numpy's C headers, from our wasm numpy wheel for the same Python.
NUMPY_VERSION      := 2.5.5
NUMPY_WHEEL        := $(THIS_DIR)../numpy/out/numpy-$(NUMPY_VERSION)-$(WHEEL_TAG).whl
NUMPY_WASM_INCLUDE := $(TOOLCHAIN_DIR)/numpy-wasm/numpy/_core/include
BUILD_DIR     := $(WORKDIR)/build
CACHE_DIR     := $(THIS_DIR).cache
OUT_DIR       := $(THIS_DIR)out

TOOLCHAIN_BIN := $(TOOLCHAIN_DIR)/bin
CMAKE         := $(TOOLCHAIN_BIN)/cmake
HOST_PYVENV   := $(TOOLCHAIN_DIR)/pyvenv
HOST_PYTHON   := $(HOST_PYVENV)/bin/python
WASM_OPT      := $(TOOLCHAIN_DIR)/binaryen/bin/wasm-opt
WASM_METADCE  := $(TOOLCHAIN_DIR)/binaryen/bin/wasm-metadce

# Source trees.
DPY_SRC      := $(BUILD_DIR)/src/duckdb-python-$(DUCKDB_PYTHON_VERSION)
# external/duckdb inside the duckdb-python tree (loader's default
# DUCKDB_SOURCE_PATH). We extract core here and patch it.
CORE_SRC     := $(DPY_SRC)/external/duckdb
CMAKE_BUILD  := $(BUILD_DIR)/cmake-build

# Out-of-tree extension sources (extracted from pinned-ref tarballs).
INET_TARBALL  := $(CACHE_DIR)/duckdb-inet-$(INET_REF).tar.gz
INET_SRC      := $(BUILD_DIR)/ext-src/duckdb-inet-$(INET_REF)
EXCEL_TARBALL := $(CACHE_DIR)/duckdb-excel-$(EXCEL_REF).tar.gz
EXCEL_SRC     := $(BUILD_DIR)/ext-src/duckdb-excel-$(EXCEL_REF)
HTTPFS_TARBALL := $(CACHE_DIR)/duckdb-httpfs-$(HTTPFS_REF).tar.gz
HTTPFS_SRC     := $(BUILD_DIR)/ext-src/duckdb-httpfs-$(HTTPFS_REF)

# excel native-dep cross-builds (expat + minizip-ng) into a shared prefix.
EXCEL_DEPS_DIR    := $(BUILD_DIR)/excel-deps
EXCEL_DEPS_PREFIX := $(EXCEL_DEPS_DIR)/install
EXPAT_TARBALL     := $(CACHE_DIR)/expat-$(EXPAT_VERSION).tar.gz
EXPAT_SRC         := $(EXCEL_DEPS_DIR)/src/expat-$(EXPAT_VERSION)
MINIZIP_TARBALL   := $(CACHE_DIR)/minizip-ng-$(MINIZIP_VERSION).tar.gz
MINIZIP_SRC       := $(EXCEL_DEPS_DIR)/src/minizip-ng-$(MINIZIP_VERSION)
# cpython's wasi zlib (built by ../cpython); reused for excel + minizip-ng.
ZLIB_ROOT         := $(CPYTHON_WASI_DIR)/deps

# Cached tarballs (in-tree, survive `make clean`).
DPY_TARBALL  := $(CACHE_DIR)/duckdb-python-$(DUCKDB_PYTHON_VERSION).tar.gz
# Reuse the sibling's cached core tarball if present, else download our own.
CORE_TARBALL := $(CORE_DIR)/.cache/duckdb-$(DUCKDB_VERSION).tar.gz
CORE_TARBALL_LOCAL := $(CACHE_DIR)/duckdb-$(DUCKDB_VERSION).tar.gz


WHEEL := $(OUT_DIR)/duckdb-$(DUCKDB_PYTHON_VERSION)-$(DPY_WHEEL_TAG).whl

# Host arch for the CMake tarball.
HOST_ARCH := $(shell uname -m)
ifeq ($(HOST_ARCH),x86_64)
  CMAKE_TARBALL_ARCH := linux-x86_64
else ifeq ($(HOST_ARCH),aarch64)
  CMAKE_TARBALL_ARCH := linux-aarch64
else ifeq ($(HOST_ARCH),arm64)
  CMAKE_TARBALL_ARCH := linux-aarch64
else
  $(error unsupported host arch: $(HOST_ARCH))
endif
CMAKE_TARBALL_URL := https://github.com/Kitware/CMake/releases/download/v$(CMAKE_VERSION)/cmake-$(CMAKE_VERSION)-$(CMAKE_TARBALL_ARCH).tar.gz
CMAKE_TARBALL     := $(CACHE_DIR)/cmake-$(CMAKE_VERSION)-$(CMAKE_TARBALL_ARCH).tar.gz

# binaryen release asset arch (note: x86_64-linux / aarch64-linux — the opposite
# word order from CMake's linux-x86_64).
ifeq ($(HOST_ARCH),x86_64)
  BINARYEN_ARCH := x86_64-linux
else
  BINARYEN_ARCH := aarch64-linux
endif
BINARYEN_TARBALL_URL := https://github.com/WebAssembly/binaryen/releases/download/version_$(BINARYEN_VERSION)/binaryen-version_$(BINARYEN_VERSION)-$(BINARYEN_ARCH).tar.gz
BINARYEN_TARBALL     := $(CACHE_DIR)/binaryen-version_$(BINARYEN_VERSION)-$(BINARYEN_ARCH).tar.gz

# ---- debug symbols (DEBUG=1) --------------------------------------------
# `make DEBUG=1` adds DWARF (-g) to every TU (DuckDB core + the nanobind
# binding + our support objects) without lowering optimization (-O2 stays,
# build type stays Release) and never strips, so _duckdb.so can be debugged
# at source level in a DWARF-aware wasm engine — handy for chasing C++
# faults (e.g. the documented exception-matching crash). -g is appended to
# DPY_CFLAGS, so it flows into CMAKE_C_FLAGS/CMAKE_CXX_FLAGS. A mode flip
# bumps the build-mode stamp below, which is a prerequisite of the CMake
# configure (forcing a reconfigure so the new flags take) and of the
# hand-compiled MMAN objects. The wheel keeps its normal filename, so
# a DEBUG build OVERWRITES the release wheel in out/ — rebuild without DEBUG
# before the root `make` collects into dist/.
#
# NOTE: a -g build of DuckDB core is LARGE (DWARF for the whole engine) and
# the .so grows accordingly; this is expected.
DEBUG ?=
DEBUG_CFLAGS := $(if $(DEBUG),-g,)
# nanobind_add_module strips the module at link time in Release
# (nanobind_strip: -Wl,-s), which deletes DWARF *and* the name section, so a
# plain -g build would still ship symbol-less (stack traces show
# wasm-function[NNNN] indices). For DEBUG, DUCKDB_PY_NOSTRIP (our
# patches-dpy/0002) turns that off, so the DWARF and the names survive.
#
# Otherwise the strip keeps dylink.0 (wasm-ld always does) and, through
# STRIP_KEEP_FLAGS, target_features: binaryen reads the module's features
# from it, and without it rejects the bulk-memory and exception-handling
# code (wasm-opt: "memory.fill operations require bulk memory").
DEBUG_CMAKE_ARGS := $(if $(DEBUG),-DDUCKDB_PY_NOSTRIP=ON,)
STRIP_KEEP_FLAGS := $(if $(DEBUG),,-Wl,--keep-section=target_features)

# ---- link-time optimization (LTO=1 | LTO=full | LTO=thin) ----------------
# Opt-in, off by default. LTO is the only pass that collapses DuckDB's
# template-instantiation bloat (wasm-opt runs too late, after the IR is lowered).
# The link does whole-program codegen and is memory-hungry (a DuckDB-scale link
# can need many GB; run it on a large machine / CI).
#   LTO=1 / LTO=full   full LTO  (-flto)        smallest, highest memory
#   LTO=thin           ThinLTO   (-flto=thin)   most of the win, far less memory
LTO ?=
ifeq ($(LTO),thin)
  LTO_FLAGS := -flto=thin
else ifneq ($(LTO),)
  LTO_FLAGS := -flto
endif

# Wasm exception handling under LTO: codegen runs at link time, but the EH
# codegen settings are not encoded in the bitcode, so the LTO backend defaults to
# exception model "none" and silently drops every catch landing pad (thrown
# exceptions then escape uncaught at runtime). These three flags restore the EH
# config for the link-time codegen; all three are required. They go through
# --append-lld-flag because the default wasip2 linker (wasm-component-ld) rejects
# a bare -Wl,-mllvm,-w... value.
#   -exception-model=wasm       select the wasm EH model (else EH is dropped)
#   -wasm-enable-eh             enable wasm EH lowering in the backend
#   -wasm-use-legacy-eh=false   emit standard EH (try_table), not legacy
#                               try/catch/rethrow that modern engines reject
ifneq ($(LTO_FLAGS),)
  LTO_LINK_FLAGS := -Wl,--append-lld-flag=-mllvm -Wl,--append-lld-flag=-exception-model=wasm \
                    -Wl,--append-lld-flag=-mllvm -Wl,--append-lld-flag=-wasm-enable-eh \
                    -Wl,--append-lld-flag=-mllvm -Wl,--append-lld-flag=-wasm-use-legacy-eh=false
endif
# Sanity-check an LTO build: `wasm-dis _duckdb.so | grep -c try_table` should be
# in the tens of thousands (not a few hundred) and `grep -c rethrow` should be 0.

BUILD_MODE       := $(if $(DEBUG),debug,release)$(if $(LTO),+lto.$(LTO),)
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

# ---- compile / link flags ------------------------------------------------

WASI_EMULATED_DEFS := -D_WASI_EMULATED_SIGNAL \
                      -D_WASI_EMULATED_GETPID \
                      -D_WASI_EMULATED_PROCESS_CLOCKS \
                      -D_WASI_EMULATED_MMAN

# signal/getpid/process-clocks are left as import-dynamic env imports: the
# embedding's libpython.so links those emulated libs and so EXPORTS their
# symbols (see ../cpython/Makefile). It does NOT link emulated-mman, so
# mmap/munmap are handled separately below (whole-archived into the module).
WASI_EMULATED_LIBS := -lwasi-emulated-signal \
                      -lwasi-emulated-getpid \
                      -lwasi-emulated-process-clocks

# mmap/munmap/mprotect: link wasi-libc's emulated-mman implementation as an
# OBJECT (extracted from the .a) rather than via -lwasi-emulated-mman.
# --whole-archive does NOT define them locally in this shared-module +
# import-dynamic link (they stay env imports); linking the object directly
# does (an explicit object's strong definitions always win — verified).
EMULATED_MMAN_ARCHIVE := $(WASI_SYSROOT_SHARED)/libwasi-emulated-mman.a
EMULATED_MMAN_OBJ     := $(BUILD_DIR)/wasi-emulated-mman.o
# madvise: wasi-libc has no implementation at all; local no-op (see the .c).
MMAN_STUB_SRC := $(THIS_DIR)wasi-mman-stub.c
MMAN_STUB_OBJ := $(BUILD_DIR)/wasi-mman-stub.o

# Applied to every TU (core + binding). Mirrors ../duckdb plus the wasm
# CPython include for the binding's Python.h.
# -fwasm-exceptions: wasm EH (DuckDB's error model is C++ exceptions).
# -mllvm -wasm-use-legacy-eh=false: emit the STANDARDIZED exception-handling
#   proposal (try_table / throw_ref / exnref) instead of LLVM's default
#   legacy EH (try / catch / rethrow / delegate), which modern engines have
#   dropped. The C++ runtime ABI is identical for both (same __cxa_throw /
#   personality / __wasm_lpad_context imports), so this is a pure codegen
#   change — no runtime-symbol impact.
# -fvisibility=hidden + -fvisibility-inlines-hidden: keep duckdb's own
# symbols (and the inline C++ it instantiates) local to the module. libc++'s
# own symbols keep their default visibility (its _LIBCPP_EXPORTED_FROM_ABI
# annotations), so references to them are imports, which link to the
# runtime's libc++.so / libc++abi.so. PyInit__duckdb stays exported
# (PyMODINIT_FUNC forces default visibility on it).
DPY_CFLAGS := -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
              -fvisibility=hidden -fvisibility-inlines-hidden \
              -DDUCKDB_WASM=1 \
              -DFSST_MUST_ALIGN \
              -include $(THIS_DIR)../wasi-compat/wasi-sdk-35.h \
              $(WASI_EMULATED_DEFS) \
              -fPIC -O2 $(DEBUG_CFLAGS) $(LTO_FLAGS) \
              -isystem $(CPYTHON_INCLUDE)

# Final _duckdb module link: the proven import-dynamic pattern from
# ../pyyaml / ../cffi — leave Python C API + libc symbols as env imports
# resolved at .so-load time by the embedding's dyld, rather than
# hard-linking libpython. Module libraries use CMAKE_MODULE_LINKER_FLAGS.
#
# EXCEPTION: mmap/munmap/madvise are linked LOCALLY, not imported. The
# embedding does not export them (libpython.so omits emulated-mman), so an
# import would be unresolved at load. We link wasi-libc's emulated-mman
# object (mmap/munmap/mprotect) + a madvise no-op object directly, so their
# strong definitions land in the module — no env import, no NEEDED.
# -fwasm-exceptions at link: required so clang drives the wasm-EH-aware link
# (personality / exception-tag handling) consistently with our eh runtime.
# $(LTO_FLAGS) at link: with LTO=1 the duckdb TUs are bitcode, so the final link
# is where the whole-program LTO codegen happens — the flag must be present here
# too for clang to drive wasm-ld's LTO plugin (this is the memory-heavy step).
DPY_MODULE_LDFLAGS := -fwasm-exceptions $(LTO_FLAGS) $(LTO_LINK_FLAGS) $(STRIP_KEEP_FLAGS) \
                      -Wl,--no-entry \
                      -Wl,--unresolved-symbols=import-dynamic \
                      -Wl,--allow-undefined \
                      -L$(WASI_SYSROOT_SHARED) -Wl,-l:libc.so \
                      $(WASI_EMULATED_LIBS) \
                      $(EMULATED_MMAN_OBJ) $(MMAN_STUB_OBJ)

# Link the shared C++ runtime: the module NEEDs libc++.so, libc++abi.so and
# libunwind.so (which defines the __cpp_exception tag every C++ module
# shares), and imports operator new/delete, the __cxa_* exception ABI and
# _Unwind_* from them. The -l: names pick the shared libraries over the
# static archives in the same directory. These go through
# CMAKE_CXX_STANDARD_LIBRARIES, which CMake appends after the objects.
DPY_CXX_STANDARD_LIBS := -L$(CXX_EH_LIBDIR) -l:libc++.so -l:libc++abi.so -l:libunwind.so

# ---- phony entry points --------------------------------------------------

.PHONY: all toolchain configure wheel clean cpython check-host-deps

all: wheel

check-host-deps:
	@command -v curl >/dev/null || { echo "ERROR: curl not on PATH"; exit 1; }
	@command -v tar  >/dev/null || { echo "ERROR: tar not on PATH";  exit 1; }
	@command -v patch >/dev/null || { echo "ERROR: patch not on PATH"; exit 1; }
	@command -v go   >/dev/null || { echo "ERROR: go not on PATH (zip-wheel.go)"; exit 1; }
	@command -v uv   >/dev/null || { echo "ERROR: uv not on PATH (host nanobind venv)"; exit 1; }
	@test -d $(WASI_SDK_PATH) || { echo "ERROR: WASI_SDK_PATH=$(WASI_SDK_PATH) missing"; exit 1; }

# wasm CPython built on demand by ../cpython (its own up-to-date check).
cpython:
	$(MAKE) -C $(CPYTHON_DIR) PYTHON=$(PYTHON)

# =============================================================================
# Stage 1: toolchain (host nanobind venv + cmake + wasm numpy headers)
# =============================================================================

toolchain: $(CMAKE) $(HOST_PYTHON) $(WASM_OPT) $(NUMPY_WASM_INCLUDE)

$(CMAKE_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(CMAKE_TARBALL_URL)
	mv $@.tmp $@

$(CMAKE): | $(CMAKE_TARBALL)
	@mkdir -p $(TOOLCHAIN_BIN)
	tar -xzf $(CMAKE_TARBALL) -C $(TOOLCHAIN_DIR) --strip-components=1
	@test -x $@ || (echo "cmake tarball didn't ship bin/cmake at $@"; exit 1)
	@$@ --version | head -1

# binaryen (wasm-opt) — prebuilt release. Extracted under toolchain/binaryen/
# (the tarball's top dir is binaryen-version_<v>/, stripped to binaryen/).
$(BINARYEN_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(BINARYEN_TARBALL_URL)
	mv $@.tmp $@

$(WASM_OPT): | $(BINARYEN_TARBALL)
	@mkdir -p $(TOOLCHAIN_DIR)/binaryen
	tar -xzf $(BINARYEN_TARBALL) -C $(TOOLCHAIN_DIR)/binaryen --strip-components=1
	@test -x $@ || (echo "binaryen tarball didn't ship bin/wasm-opt at $@"; exit 1)
	@$@ --version

# Host venv carries nanobind only: its CMake config package and the C++
# sources nanobind_build_library compiles (for the target), NOT a target
# python.
$(HOST_PYTHON): $(THIS_DIR)Makefile | check-host-deps cpython
	@mkdir -p $(TOOLCHAIN_DIR)
	rm -rf $(HOST_PYVENV)
	uv venv --python $(BUILD_PYTHON) $(HOST_PYVENV)
	uv pip install --python $(HOST_PYTHON) nanobind==$(NANOBIND_VERSION)

$(NUMPY_WHEEL):
	$(MAKE) -C $(THIS_DIR)../numpy PYTHON=$(PYTHON)

# The headers only (numpy/_core/include), checked to be the wasm32 ones.
$(NUMPY_WASM_INCLUDE): $(NUMPY_WHEEL)
	rm -rf $(TOOLCHAIN_DIR)/numpy-wasm
	@mkdir -p $(TOOLCHAIN_DIR)/numpy-wasm
	unzip -q $(NUMPY_WHEEL) 'numpy/_core/include/*' -d $(TOOLCHAIN_DIR)/numpy-wasm
	grep -q 'NPY_SIZEOF_LONG 4' $@/numpy/_numpyconfig.h
	touch $@

# =============================================================================
# Stage 2: source fetch + extract + patch
# =============================================================================

$(DPY_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(DUCKDB_PYTHON_TARBALL_URL)
	mv $@.tmp $@

# Prefer the sibling ../duckdb cached core tarball; fall back to our own.
$(CORE_TARBALL_LOCAL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	@if [ -f "$(CORE_TARBALL)" ]; then \
	   echo "  reusing sibling core tarball $(CORE_TARBALL)"; \
	   cp "$(CORE_TARBALL)" $@; \
	 else \
	   echo "  downloading core tarball"; \
	   curl -fsSL -o $@.tmp $(DUCKDB_TARBALL_URL); mv $@.tmp $@; \
	 fi

# Extract duckdb-python, extract core into external/duckdb, apply the
# sibling's porting patches to core. Sentinel rebuilds on patch change.
$(BUILD_DIR)/.patched: $(DPY_TARBALL) $(CORE_TARBALL_LOCAL) $(CORE_PATCHES) $(DPY_PATCHES)
	@mkdir -p $(BUILD_DIR)/src
	rm -rf $(DPY_SRC)
	tar -xzf $(DPY_TARBALL) -C $(BUILD_DIR)/src
	@# external/duckdb is an (empty) submodule dir in the tarball; replace
	@# it with the real core source. The parent external/ already exists.
	rm -rf $(CORE_SRC)
	tar -xzf $(CORE_TARBALL_LOCAL) -C $(BUILD_DIR)/src
	@# core tarball unpacks as duckdb-$(DUCKDB_VERSION)/; move into place.
	mv $(BUILD_DIR)/src/duckdb-$(DUCKDB_VERSION) $(CORE_SRC)
	@for p in $(CORE_PATCHES); do \
	    echo "  applying core patch $$p"; \
	    (cd $(CORE_SRC) && patch -p1 --no-backup-if-mismatch < $$p) || exit 1; \
	done
	@for p in $(DPY_PATCHES); do \
	    echo "  applying duckdb-python patch $$p"; \
	    (cd $(DPY_SRC) && patch -p1 --no-backup-if-mismatch < $$p) || exit 1; \
	done
	@# A re-extraction means every source file is newer than the existing
	@# cmake-build, which (a) leaves the configured CMake build system stale and
	@# (b) makes `cmake --build` trigger an internal reconfigure that runs WITHOUT
	@# our DUCKDB_<EXT>_DIRECTORY env vars (so extensions get re-fetched unpatched
	@# and fail, e.g. httpfs -> find_package(OpenSSL)). Wipe cmake-build so the
	@# next configure is clean (and CMakeCache.txt is created fresh, which also
	@# lets make see it as new and rebuild the module — otherwise a no-op
	@# reconfigure leaves the cache mtime unchanged and the build "does nothing").
	rm -rf $(CMAKE_BUILD)
	touch $@

# =============================================================================
# Stage 3: CMake configure
# =============================================================================
#
# Cross-config notes: see "Cross-compiling against the wasm CPython" above.
#   * Python symbols are NOT linked — DPY_MODULE_LDFLAGS resolves them as
#     dynamic env imports at load (same model as the other wheels), so we
#     deliberately avoid pointing PYTHON_LIBRARY at a hard link.
#   * Core options mirror ../duckdb: threads off, jemalloc off, httplib
#     off, explicit platform, fake git version. Extension autoload/install
#     OFF (wasi can't fetch). BUILD_EXTENSIONS is our reduced set.

# Out-of-tree extension source fetch (GitHub archive at the pinned ref).

# Apply core's own patches for extension $(1) (the ones its APPLY_PATCHES
# would, see above) to the extracted source in $(2).
define EXT_UPSTREAM_PATCH
	@for p in $(CORE_SRC)/.github/patches/extensions/$(1)/*.patch; do \
	    [ -f "$$p" ] || continue; \
	    echo "  applying upstream $(1) patch $$(basename $$p)"; \
	    (cd $(2) && patch -p1 --no-backup-if-mismatch < $$p) || exit 1; \
	done
endef
$(INET_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(INET_TARBALL_URL)
	mv $@.tmp $@

$(INET_SRC)/CMakeLists.txt: $(INET_TARBALL) $(BUILD_DIR)/.patched
	@mkdir -p $(BUILD_DIR)/ext-src
	rm -rf $(INET_SRC)
	tar -xzf $(INET_TARBALL) -C $(BUILD_DIR)/ext-src
	@test -f $@ || { echo "ERROR: inet tarball missing CMakeLists.txt at $@"; exit 1; }
	$(call EXT_UPSTREAM_PATCH,inet,$(INET_SRC))
	touch $@

$(EXCEL_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(EXCEL_TARBALL_URL)
	mv $@.tmp $@

$(HTTPFS_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(HTTPFS_TARBALL_URL)
	mv $@.tmp $@

# httpfs: extract → apply wasi patches (curl/openssl out, wasi:http in) →
# copy our wasi:http transport + vendored wit-bindgen bindings into src/.
# Re-runs if a patch or the wasi client source changes.
HTTPFS_WASI_SRCS := $(WASI_HTTP_DIR)/wasi_http_client.cpp $(WASI_HTTP_DIR)/http_client.c $(WASI_HTTP_DIR)/http_client.h
$(HTTPFS_SRC)/.prepared: $(HTTPFS_TARBALL) $(HTTPFS_PATCHES) $(HTTPFS_WASI_SRCS) $(BUILD_DIR)/.patched
	@mkdir -p $(BUILD_DIR)/ext-src
	rm -rf $(HTTPFS_SRC)
	tar -xzf $(HTTPFS_TARBALL) -C $(BUILD_DIR)/ext-src
	$(call EXT_UPSTREAM_PATCH,httpfs,$(HTTPFS_SRC))
	@for p in $(HTTPFS_PATCHES); do \
	    echo "  applying httpfs patch $$p"; \
	    (cd $(HTTPFS_SRC) && patch -p1 --no-backup-if-mismatch < $$p) || exit 1; \
	done
	cp $(HTTPFS_WASI_SRCS) $(HTTPFS_SRC)/src/http/
	touch $@

$(EXCEL_SRC)/CMakeLists.txt: $(EXCEL_TARBALL) $(BUILD_DIR)/.patched
	@mkdir -p $(BUILD_DIR)/ext-src
	rm -rf $(EXCEL_SRC)
	tar -xzf $(EXCEL_TARBALL) -C $(BUILD_DIR)/ext-src
	@test -f $@ || { echo "ERROR: excel tarball missing CMakeLists.txt at $@"; exit 1; }
	$(call EXT_UPSTREAM_PATCH,excel,$(EXCEL_SRC))
	touch $@

# ---- excel native deps: expat + minizip-ng (wasi static libs) -----------
# expat: XML_POOR_ENTROPY + all real entropy sources off — wasi-libc has
# no arc4random/getrandom and the cross-compile feature checks false-
# positive on arc4random_buf. Entropy quality is irrelevant for xlsx.
EXCEL_DEPS_CFLAGS := -fPIC -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS -D_WASI_EMULATED_MMAN

$(EXPAT_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(EXPAT_URL)
	mv $@.tmp $@

$(EXPAT_SRC)/CMakeLists.txt: $(EXPAT_TARBALL)
	@mkdir -p $(EXCEL_DEPS_DIR)/src
	rm -rf $(EXPAT_SRC)
	tar -xzf $(EXPAT_TARBALL) -C $(EXCEL_DEPS_DIR)/src
	touch $@

$(EXCEL_DEPS_PREFIX)/lib/libexpat.a: $(EXPAT_SRC)/CMakeLists.txt | $(CMAKE)
	$(CMAKE) -S $(EXPAT_SRC) -B $(EXPAT_SRC)/build-wasi \
	    -DCMAKE_TOOLCHAIN_FILE=$(WASI_SDK_PATH)/share/cmake/wasi-sdk-p2.cmake \
	    -DCMAKE_INSTALL_PREFIX=$(EXCEL_DEPS_PREFIX) -DCMAKE_BUILD_TYPE=Release \
	    -DEXPAT_BUILD_TESTS=OFF -DEXPAT_BUILD_EXAMPLES=OFF -DEXPAT_BUILD_TOOLS=OFF \
	    -DEXPAT_BUILD_DOCS=OFF -DEXPAT_SHARED_LIBS=OFF \
	    -DEXPAT_WITH_GETRANDOM=OFF -DEXPAT_WITH_SYS_GETRANDOM=OFF \
	    -DEXPAT_DEV_URANDOM=OFF -DEXPAT_WITH_LIBBSD=OFF \
	    -DHAVE_ARC4RANDOM_BUF=OFF -DHAVE_ARC4RANDOM=OFF \
	    -DCMAKE_C_FLAGS='$(EXCEL_DEPS_CFLAGS) -DXML_POOR_ENTROPY'
	$(CMAKE) --build $(EXPAT_SRC)/build-wasi --parallel $(JOBS)
	$(CMAKE) --install $(EXPAT_SRC)/build-wasi
	@printf '✓  expat: '; ls -lh $@ | awk '{print $$5"  "$$NF}'

$(MINIZIP_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(MINIZIP_URL)
	mv $@.tmp $@

$(MINIZIP_SRC)/CMakeLists.txt: $(MINIZIP_TARBALL)
	@mkdir -p $(EXCEL_DEPS_DIR)/src
	rm -rf $(MINIZIP_SRC)
	tar -xzf $(MINIZIP_TARBALL) -C $(EXCEL_DEPS_DIR)/src
	touch $@

# minizip-ng needs zlib (cpython's). zlib-only backend.
$(EXCEL_DEPS_PREFIX)/lib/libminizip-ng.a: $(MINIZIP_SRC)/CMakeLists.txt | $(CMAKE) cpython
	$(CMAKE) -S $(MINIZIP_SRC) -B $(MINIZIP_SRC)/build-wasi \
	    -DCMAKE_TOOLCHAIN_FILE=$(WASI_SDK_PATH)/share/cmake/wasi-sdk-p2.cmake \
	    -DCMAKE_INSTALL_PREFIX=$(EXCEL_DEPS_PREFIX) -DCMAKE_BUILD_TYPE=Release \
	    -DBUILD_SHARED_LIBS=OFF -DMZ_COMPAT=OFF \
	    -DMZ_BZIP2=OFF -DMZ_LZMA=OFF -DMZ_ZSTD=OFF -DMZ_OPENSSL=OFF -DMZ_LIBBSD=OFF \
	    -DMZ_PKCRYPT=OFF -DMZ_WZAES=OFF -DMZ_ICONV=OFF \
	    -DMZ_FETCH_LIBS=OFF -DMZ_FORCE_FETCH_LIBS=OFF -DMZ_ZLIB=ON \
	    -DZLIB_ROOT=$(ZLIB_ROOT) -DZLIB_LIBRARY=$(ZLIB_ROOT)/lib/libz.a \
	    -DZLIB_INCLUDE_DIR=$(ZLIB_ROOT)/include \
	    -DCMAKE_C_FLAGS='$(EXCEL_DEPS_CFLAGS)'
	$(CMAKE) --build $(MINIZIP_SRC)/build-wasi --parallel $(JOBS)
	$(CMAKE) --install $(MINIZIP_SRC)/build-wasi
	@printf '✓  minizip-ng: '; ls -lh $@ | awk '{print $$5"  "$$NF}'

EXCEL_DEPS := $(EXCEL_DEPS_PREFIX)/lib/libexpat.a $(EXCEL_DEPS_PREFIX)/lib/libminizip-ng.a

configure: $(CMAKE_BUILD)/CMakeCache.txt

# Depends on this Makefile too: the configure flags (build type, strip
# redirect, debug flags) are defined here, so a change to our build logic
# must reconfigure even when nothing upstream moved.
$(CMAKE_BUILD)/CMakeCache.txt: $(BUILD_DIR)/.patched $(INET_SRC)/CMakeLists.txt $(EXCEL_SRC)/CMakeLists.txt $(EXCEL_DEPS) $(HTTPFS_SRC)/.prepared $(CMAKE) $(HOST_PYTHON) $(NUMPY_WASM_INCLUDE) $(BUILD_MODE_STAMP) $(THIS_DIR)Makefile | cpython
	@mkdir -p $(CMAKE_BUILD)
	@NANOBIND_DIR=$$($(HOST_PYTHON) -m nanobind --cmake_dir); \
	 echo "  nanobind cmake dir: $$NANOBIND_DIR"; \
	 cd $(CMAKE_BUILD) && \
	 _PYTHON_SYSCONFIGDATA_NAME=$(CPYTHON_SYSCONFIG_NAME) \
	 PYTHONPATH=$(CPYTHON_SYSCONFIG_DIR) \
	 DUCKDB_INET_DIRECTORY=$(INET_SRC) \
	 DUCKDB_EXCEL_DIRECTORY=$(EXCEL_SRC) \
	 DUCKDB_HTTPFS_DIRECTORY=$(HTTPFS_SRC) \
	 $(CMAKE) $(DPY_SRC) \
	    -DCMAKE_TOOLCHAIN_FILE=$(WASI_SDK_PATH)/share/cmake/wasi-sdk-p2.cmake \
	    -DCMAKE_PROJECT_INCLUDE=$(THIS_DIR)cmake-wasi/wasi-link-features.cmake \
	    -DCMAKE_BUILD_TYPE=Release \
	    -DCMAKE_PREFIX_PATH=$(EXCEL_DEPS_PREFIX) \
	    -DZLIB_ROOT=$(ZLIB_ROOT) \
	    -Dnanobind_ROOT=$$NANOBIND_DIR \
	    -DPython_EXECUTABLE=$(HOST_PYTHON) \
	    -DPython_INCLUDE_DIR=$(CPYTHON_INCLUDE) \
	    -DPython_NumPy_INCLUDE_DIR=$(NUMPY_WASM_INCLUDE) \
	    -DPython_SOABI=cpython-$(PY_NODOT)-wasm32-wasi \
	    -DPython_SOSABI=abi3 \
	    -DSKBUILD_SABI_COMPONENT=Development.SABIModule \
	    -DDUCKDB_SOURCE_PATH=$(CORE_SRC) \
	    -DBUILD_EXTENSIONS='$(BUILD_EXTENSIONS)' \
	    -DSKIP_EXTENSIONS=icu \
	    -DENABLE_EXTENSION_AUTOLOADING=OFF \
	    -DENABLE_EXTENSION_AUTOINSTALL=OFF \
	    -DDISABLE_THREADS=ON \
	    -DENABLE_JEMALLOC=OFF \
	    -DENABLE_BUILTIN_HTTPLIB=OFF \
	    -DDUCKDB_EXPLICIT_PLATFORM=wasi_wasm32 \
	    -DOVERRIDE_GIT_DESCRIBE=v$(DUCKDB_VERSION) \
	    -DCMAKE_C_FLAGS='$(DPY_CFLAGS)' \
	    -DCMAKE_CXX_FLAGS='$(DPY_CFLAGS)' \
	    -DCMAKE_MODULE_LINKER_FLAGS='$(DPY_MODULE_LDFLAGS)' \
	    -DCMAKE_SHARED_LINKER_FLAGS='$(DPY_MODULE_LDFLAGS)' \
	    -DCMAKE_CXX_STANDARD_LIBRARIES='$(DPY_CXX_STANDARD_LIBS)' \
	    -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF \
	    -DCMAKE_C_COMPILER_TARGET=wasm32-wasip2 \
	    -DCMAKE_CXX_COMPILER_TARGET=wasm32-wasip2 \
	    $(DEBUG_CMAKE_ARGS)
	@# A reconfigure can change the link-time strip (DEBUG toggles
	@# DUCKDB_PY_NOSTRIP) without changing any object, so CMake would consider
	@# the module up-to-date and never relink it. Drop the
	@# stale module so the next `cmake --build` relinks it (link-only — the
	@# DWARF-bearing objects are cached and not recompiled).
	@rm -f $(CMAKE_BUILD)/_duckdb*.so

# =============================================================================
# Stage 4: build the _duckdb module
# =============================================================================

# Extract wasi-libc's emulated-mman object (mmap/munmap/mprotect) from the .a
# so it can be linked as a plain object (see DPY_MODULE_LDFLAGS for why).
$(EMULATED_MMAN_OBJ): $(EMULATED_MMAN_ARCHIVE)
	@mkdir -p $(BUILD_DIR)
	$(WASI_SDK_PATH)/bin/llvm-ar x --output=$(BUILD_DIR) $(EMULATED_MMAN_ARCHIVE) mman.c.obj
	mv $(BUILD_DIR)/mman.c.obj $@

# madvise stub object, linked into the module (see DPY_MODULE_LDFLAGS).
$(MMAN_STUB_OBJ): $(MMAN_STUB_SRC) $(BUILD_MODE_STAMP) | $(CMAKE)
	@mkdir -p $(BUILD_DIR)
	@# -D_WASI_EMULATED_MMAN: wasi's <sys/mman.h> #errors without it.
	$(WASI_SDK_PATH)/bin/clang --target=wasm32-wasip2 -O2 $(DEBUG_CFLAGS) -fPIC -fvisibility=hidden \
	    -D_WASI_EMULATED_MMAN -c $< -o $@

# Keep-list for the post-link export prune (see the metadce step below). The
# -shared link exports every default-visibility symbol; that's ~283 entries,
# almost all of them third-party vendored API (duckdb_zstd / duckdb_lz4 /
# duckdb_yyjson, whose ZSTDLIB_VISIBLE / LZ4LIB_API macros force
# visibility("default") past our -fvisibility=hidden). None of that is a public surface — the module only needs
# to expose PyInit__duckdb (the import hook), _initialize + __wasm_apply_data_relocs
# (the dyld's reactor-init + relocation entry points). keep-graph.py adds
# every export the module also imports through the GOT (its own vtables,
# typeinfo and address-taken functions, reached that way because they're
# preemptible): the linker resolves those imports from its exports.
WASM_EXPORTS_GRAPH := $(THIS_DIR)wasm-keep-exports.json
KEEP_GRAPH         := $(THIS_DIR)keep-graph.py

$(BUILD_DIR)/$(DPY_MODULE): $(CMAKE_BUILD)/CMakeCache.txt $(EMULATED_MMAN_OBJ) $(MMAN_STUB_OBJ) $(WASM_OPT) $(WASM_EXPORTS_GRAPH) $(KEEP_GRAPH)
	@echo "  building _duckdb with JOBS=$(JOBS) (nproc=$(NPROC), mem=$(MEM_GB)GB)"
	$(CMAKE) --build $(CMAKE_BUILD) --parallel $(JOBS) --target _duckdb
	@# Locate the built module (nanobind names it _duckdb.abi3.so).
	@found=$$(find $(CMAKE_BUILD) -name '$(DPY_MODULE)' | head -1); \
	 test -n "$$found" || { echo "ERROR: _duckdb module not found under $(CMAKE_BUILD)"; exit 1; }; \
	 cp "$$found" $@; \
	 printf '✓  _duckdb module (pre-opt): '; ls -lh $@ | awk '{print $$5}'
	@# Post-link passes (SKIPPED under DEBUG — both discard the DWARF/name info
	@# that DEBUG=1 exists to keep, and the module isn't stripped then):
	@#  1. wasm-metadce prunes the export list down to the keep-set in
	@#     $(WASM_EXPORTS_GRAPH) (PyInit + dyld reactor-init/reloc),
	@#     dropping ~279 leaked third-party exports and dead-code-
	@#     eliminating anything only those exports kept alive (e.g. zstd/lz4 file
	@#     helpers duckdb never calls). It preserves dylink.0 + every import.
	@#  2. wasm-opt -Oz reads the module's target_features section (auto-enabling
	@#     exception-handling / bulk-memory / reference-types / multivalue / ...)
	@#     and recompacts (metadce re-emits less densely), reclaiming ~20-25%.
	@if [ -z "$(DEBUG)" ]; then \
	   echo "  wasm-metadce (prune exports -> keep-set)"; \
	   $(HOST_PYTHON) $(KEEP_GRAPH) $(WASM_EXPORTS_GRAPH) $@ $@.keep.json && \
	   $(WASM_METADCE) $@ --graph-file $@.keep.json -o $@.mdce >/dev/null && mv $@.mdce $@; \
	   echo "  wasm-opt -Oz (size pass)"; \
	   $(WASM_OPT) -Oz $@ -o $@.opt && mv $@.opt $@; \
	   printf '✓  _duckdb module (metadce + wasm-opt -Oz): '; ls -lh $@ | awk '{print $$5"  "$$NF}'; \
	 else \
	   echo "  (DEBUG=1: skipping metadce + wasm-opt to preserve DWARF/name section)"; \
	 fi

# =============================================================================
# Stage 5: wheel assembly
# =============================================================================
# Layout (matches PyPI duckdb wheels, minus optional adbc/stubs for v0):
#   _duckdb.abi3.so                      compiled nanobind module (root)
#   duckdb/                              pure-Python package (imports _duckdb)

wheel: $(WHEEL)

$(WHEEL): $(BUILD_DIR)/$(DPY_MODULE) $(THIS_DIR)collect-licenses.sh $(THIS_DIR)../LICENSE
	@rm -rf $(BUILD_DIR)/wheel
	@mkdir -p $(BUILD_DIR)/wheel/duckdb
	@mkdir -p $(BUILD_DIR)/wheel/duckdb-$(DUCKDB_PYTHON_VERSION).dist-info
	cp -r $(DPY_SRC)/duckdb/. $(BUILD_DIR)/wheel/duckdb/
	cp $(BUILD_DIR)/$(DPY_MODULE) $(BUILD_DIR)/wheel/$(DPY_MODULE)
	find $(BUILD_DIR)/wheel -name '__pycache__' -type d -exec rm -rf {} +
	@# The license files of everything compiled into the module (duckdb,
	@# its third_party code, the extensions, expat, minizip-ng, nanobind,
	@# our wasi:http client), each listed as a License-File. The license
	@# expression stays upstream's.
	DPY_SRC=$(DPY_SRC) CORE_SRC=$(CORE_SRC) INET_SRC=$(INET_SRC) \
	  EXCEL_SRC=$(EXCEL_SRC) HTTPFS_SRC=$(HTTPFS_SRC) EXPAT_SRC=$(EXPAT_SRC) \
	  MINIZIP_SRC=$(MINIZIP_SRC) REPO_LICENSE=$(THIS_DIR)../LICENSE \
	  NANOBIND_PKG=$$($(HOST_PYTHON) -c 'import nanobind, os; print(os.path.dirname(nanobind.__file__))') \
	  sh $(THIS_DIR)collect-licenses.sh $(BUILD_DIR)/wheel/duckdb-$(DUCKDB_PYTHON_VERSION).dist-info/licenses
	{ printf 'Metadata-Version: 2.4\nName: duckdb\nVersion: %s\nSummary: DuckDB analytical database, cross-built for wasm32-wasip2 (nanobind binding; numpy/pandas/pyarrow optional at runtime)\nRequires-Python: >=3.12\nLicense-Expression: MIT\n' "$(DUCKDB_PYTHON_VERSION)"; \
	  cd $(BUILD_DIR)/wheel/duckdb-$(DUCKDB_PYTHON_VERSION).dist-info/licenses && find . -type f | LC_ALL=C sort | sed 's|^\./|License-File: |'; } \
	  > $(BUILD_DIR)/wheel/duckdb-$(DUCKDB_PYTHON_VERSION).dist-info/METADATA
	printf 'Wheel-Version: 1.0\nGenerator: particle-wheels-duckdb 0.1\nRoot-Is-Purelib: false\nTag: $(DPY_WHEEL_TAG)\n' \
	  > $(BUILD_DIR)/wheel/duckdb-$(DUCKDB_PYTHON_VERSION).dist-info/WHEEL
	@mkdir -p $(OUT_DIR)
	cd $(THIS_DIR) && go run zip-wheel.go $(BUILD_DIR)/wheel $(WHEEL)
	@printf '✓  duckdb wheel: '; ls -lh $(WHEEL) | awk '{print $$5"  "$$NF}'

# =============================================================================
# clean
# =============================================================================

clean:
	rm -rf $(WORKDIR) $(OUT_DIR)
	@echo "kept: $(CACHE_DIR) (tarballs, keyed on upstream version)"
