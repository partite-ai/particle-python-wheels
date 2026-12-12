# pydantic-core/Makefile — pydantic_core → wasm32-wasip2 wheel.
#
# Lightest of the cross-builds: pure Rust + PyO3, no C deps. The recipe
# is essentially cryptography's flow with AWS-LC and the host cffi
# codegen stripped out. Maturin produces a wheel against the wasm
# CPython at $(CPYTHON_INCLUDE); a post-build `wheel tags` retag yields
# the cp3XX-cp3XX-wasi_wasm32 filename the index expects.
#
# Tagged cp3XX-cp3XX, not abi3: pydantic-core doesn't enable PyO3's abi3
# feature (upstream publishes a wheel per Python version too), so its
# module uses the full C API and is built once per Python version
# (../python.mk).
#
#   make toolchain   bootstrap maturin + a host venv with `wheel`
#   make wheel       cross-build the pydantic_core wheel (newest Python;
#                    PYTHON=3.14 for 3.14)
#   make all         toolchain → wheel
#   make clean       wipe .build/ and .toolchain/ (keeps .cache/)
#
# CPython prerequisite: this build reads $(CPYTHON_INCLUDE). Sibling
# ../cpython builds it; the wheel target depends on a `cpython` phony
# that recursively invokes `make -C ../cpython`.

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# ---- versions / sources --------------------------------------------------

PYDANTIC_CORE_VERSION   := 2.50.5
PYDANTIC_CORE_SDIST_URL := https://files.pythonhosted.org/packages/source/p/pydantic_core/pydantic_core-$(PYDANTIC_CORE_VERSION).tar.gz

# pydantic-core's pyproject requires maturin>=1.16.
MATURIN_VERSION := 1.16.0

# ---- paths ---------------------------------------------------------------

WASI_SDK_PATH       ?= /opt/wasi-sdk
WASI_SYSROOT        := $(WASI_SDK_PATH)/share/wasi-sysroot
WASI_SYSROOT_SHARED := $(WASI_SYSROOT)/lib/wasm32-wasip2

# Wasm CPython we cross-build against. See cryptography/Makefile for
# the full explanation — same convention applies here.
CPYTHON_DIR      := $(THIS_DIR)../cpython
include $(THIS_DIR)../python.mk

# Off-workspace WORKDIR for the same virtiofs/utime reason as the
# other component builds.
WORKDIR       ?= $(HOME)/.cache/particle/wheels-pydantic-core/py$(PYTHON)-$(SDK_ID)
TOOLCHAIN_DIR := $(WORKDIR)/toolchain
BUILD_DIR     := $(WORKDIR)/build
CACHE_DIR     := $(THIS_DIR).cache
OUT_DIR       := $(THIS_DIR)out

# maturin doesn't depend on the Python version: one install serves all.
MATURIN_DIR   := $(HOME)/.cache/particle/wheels-pydantic-core/maturin-$(MATURIN_VERSION)
TOOLCHAIN_BIN := $(MATURIN_DIR)/bin
MATURIN       := $(TOOLCHAIN_BIN)/maturin

# Host venv — only needed for `python -m wheel tags` (the post-build
# retag pass) and as PYO3_PYTHON. On the native build of the target's
# Python version (BUILD_PYTHON, ../python.mk).
HOST_PYVENV := $(TOOLCHAIN_DIR)/pyvenv
HOST_PYTHON := $(HOST_PYVENV)/bin/python

# Source tree (extracted from the sdist).
PYDANTIC_CORE_SRC     := $(BUILD_DIR)/src/pydantic_core-$(PYDANTIC_CORE_VERSION)
PYDANTIC_CORE_TARBALL := $(CACHE_DIR)/pydantic_core-$(PYDANTIC_CORE_VERSION).tar.gz

# Final output. Maturin writes into a per-version staging dir; the
# retag pass at the bottom forces the deterministic name.
WHEEL_OUT   := $(OUT_DIR)/pydantic_core-$(PYDANTIC_CORE_VERSION)-$(WHEEL_TAG).whl
MATURIN_OUT := $(BUILD_DIR)/dist

# PyO3 cross-config for $(PYTHON), generated (pyo3-config, ../python.mk).
PYO3_CONFIG_FILE_ABS := $(BUILD_DIR)/pyo3-wasm-cpython$(PY_NODOT).txt

# ---- debug symbols (DEBUG=1) --------------------------------------------
# `make DEBUG=1` builds the wheel with DWARF (-C debuginfo=2 for the Rust
# crate, -g for any C shim) while keeping --release optimization, and never
# strips, so it can be debugged at source level in a DWARF-aware wasm
# engine. cargo treats RUSTFLAGS as part of the build fingerprint, so a
# DEBUG toggle re-triggers a rebuild on its own (no stamp needed). The wheel
# keeps its normal filename, so a DEBUG build OVERWRITES the release wheel
# in out/ — rebuild without DEBUG before the root `make` collects into dist/.
DEBUG ?=
DEBUG_CFLAGS    := $(if $(DEBUG),-g,)
DEBUG_RUSTFLAGS := $(if $(DEBUG),-C debuginfo=2,)

# ---- phony entry points --------------------------------------------------

.PHONY: all toolchain wheel clean check-host-deps cpython

all: wheel

check-host-deps:
	@command -v cargo >/dev/null || { echo "ERROR: cargo not on PATH"; exit 1; }
	@command -v curl  >/dev/null || { echo "ERROR: curl not on PATH";  exit 1; }
	@command -v tar   >/dev/null || { echo "ERROR: tar not on PATH";   exit 1; }
	@command -v uv    >/dev/null || { echo "ERROR: uv not on PATH (needed to provision the host venv for the wheel-tags retag pass)"; exit 1; }
	@test -d $(WASI_SDK_PATH)    || { echo "ERROR: WASI_SDK_PATH=$(WASI_SDK_PATH) missing"; exit 1; }

cpython:
	$(MAKE) -C $(CPYTHON_DIR) PYTHON=$(PYTHON)

# ---- toolchain bootstrap -------------------------------------------------

toolchain: $(MATURIN) $(HOST_PYTHON)

$(HOST_PYTHON): | check-host-deps cpython
	@mkdir -p $(TOOLCHAIN_DIR)
	uv venv --python $(BUILD_PYTHON) $(HOST_PYVENV)
	uv pip install --python $(HOST_PYTHON) wheel

$(MATURIN): | check-host-deps
	@mkdir -p $(MATURIN_DIR)
	cargo install --root $(MATURIN_DIR) --locked maturin@$(MATURIN_VERSION)

$(PYO3_CONFIG_FILE_ABS): $(THIS_DIR)../python.mk
	$(call pyo3-config,$@)

# ---- source fetch + extract ----------------------------------------------

$(PYDANTIC_CORE_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(PYDANTIC_CORE_SDIST_URL)
	mv $@.tmp $@

$(PYDANTIC_CORE_SRC)/pyproject.toml: $(PYDANTIC_CORE_TARBALL)
	@mkdir -p $(BUILD_DIR)/src
	rm -rf $(PYDANTIC_CORE_SRC)
	tar -xzf $(PYDANTIC_CORE_TARBALL) -C $(BUILD_DIR)/src
	touch $@

# ---- wheel build ---------------------------------------------------------

wheel: $(WHEEL_OUT)

$(WHEEL_OUT): $(PYDANTIC_CORE_SRC)/pyproject.toml $(MATURIN) $(HOST_PYTHON) $(PYO3_CONFIG_FILE_ABS) | cpython
	@mkdir -p $(OUT_DIR)
	rm -rf $(MATURIN_OUT)
	cd $(PYDANTIC_CORE_SRC) && \
	  PATH=$(TOOLCHAIN_BIN):$$PATH \
	  PYO3_CONFIG_FILE=$(PYO3_CONFIG_FILE_ABS) \
	  PYO3_CROSS=1 \
	  PYO3_PYTHON=$(HOST_PYTHON) \
	  WASI_SYSROOT=$(WASI_SYSROOT) \
	  RUSTFLAGS='-C relocation-model=pic -C link-self-contained=no -C link-arg=-Wl,--no-entry -C link-arg=-Wl,--unresolved-symbols=import-dynamic -C link-arg=-Wl,--allow-undefined -C link-arg=-L$(WASI_SYSROOT_SHARED) -C link-arg=-Wl,-l:libc.so $(DEBUG_RUSTFLAGS)' \
	  CARGO_INCREMENTAL=0 \
	  CARGO_BUILD_TARGET=wasm32-wasip2 \
	  CC=$(WASI_SDK_PATH)/bin/clang \
	  AR=$(WASI_SDK_PATH)/bin/ar \
	  CC_wasm32_wasip2=$(WASI_SDK_PATH)/bin/clang \
	  AR_wasm32_wasip2=$(WASI_SDK_PATH)/bin/ar \
	  CFLAGS_wasm32_wasip2='--target=wasm32-wasip2 --sysroot=$(WASI_SYSROOT) -isystem $(CPYTHON_INCLUDE) -fPIC $(DEBUG_CFLAGS)' \
	  CARGO_TARGET_WASM32_WASIP2_LINKER=$(WASI_SDK_PATH)/bin/clang \
	  $(MATURIN) build --release --target wasm32-wasip2 \
	    --out $(MATURIN_OUT)
	@# Maturin can't name the wasi platform; force the canonical
	@# cp3XX-cp3XX-wasi_wasm32 via `wheel tags`, then move it into out/.
	$(HOST_PYTHON) -m wheel tags --remove \
	  --python-tag $(PY_TAG) \
	  --abi-tag $(PY_TAG) \
	  --platform-tag wasi_wasm32 \
	  $(MATURIN_OUT)/pydantic_core-$(PYDANTIC_CORE_VERSION)-*.whl
	mv $(MATURIN_OUT)/$(notdir $@) $@
	@printf '✓  wheel: '; ls -lh $@ | awk '{print $$5"  "$$NF}'

# ---- clean ---------------------------------------------------------------

clean:
	rm -rf $(WORKDIR) $(OUT_DIR)
	@echo "kept: $(CACHE_DIR) (tarballs, keyed on upstream version)"
