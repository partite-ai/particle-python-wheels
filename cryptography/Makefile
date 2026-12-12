# wheels/cryptography — pyca/cryptography → wasm32-wasip2 wheel.
#
# Self-contained: every input lives under THIS_DIR (tarballs, source
# trees, toolchain binaries, build artifacts, the final wheel). The
# only outside input is the wasm32-wasip2 CPython ../cpython builds.
#
# Built once, tagged cp314-abi3: cryptography enables PyO3's abi3
# feature, so its module uses only CPython's stable ABI and loads on
# every Python from the one it's built against (the oldest in
# ../python.mk, ABI3_PYTHON) on.
#
#   make toolchain   bootstrap maturin + cmake into .toolchain/
#   make aws-lc      cross-build AWS-LC static libs for wasm32-wasip2
#   make wheel       build cryptography-$(CRYPTOGRAPHY_VERSION)-*.whl
#   make all         toolchain → aws-lc → wheel
#   make clean       wipe .build/ and .toolchain/ (keeps .cache/)
#
# CPython prerequisite: this build links against the wasm libpython
# ($(CPYTHON_LIB)) and reads its headers.
# Sibling `../cpython` builds them; the wheel target depends on a
# `cpython` phony that recursively invokes `make -C ../cpython`.

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# ---- versions / sources --------------------------------------------------

CRYPTOGRAPHY_VERSION := 51.0.1
CRYPTOGRAPHY_SDIST_URL := https://files.pythonhosted.org/packages/e5/a7/3c9b78fd33e9c264b88fb9233dba784eb3516c892386b404f93e4cb5c68b/cryptography-$(CRYPTOGRAPHY_VERSION).tar.gz

# AWS-LC release with wasm32-wasi support. Track the ref cryptography's CI
# tests against (.github/workflows/ci.yml at the CRYPTOGRAPHY_VERSION tag:
# 51.0.1 pins v5.15.0), so we use something they themselves test.
AWS_LC_REV := v5.15.0
AWS_LC_TARBALL_URL := https://github.com/aws/aws-lc/archive/refs/tags/$(AWS_LC_REV).tar.gz

# maturin and cmake versions we install into .toolchain/. cryptography's
# pyproject requires maturin>=1.14.1.
MATURIN_VERSION := 1.16.0
CMAKE_VERSION   := 3.30.5
# bindgen-cli is invoked by openssl-sys's build.rs to generate Rust FFI
# bindings from AWS-LC's headers (the AWS-LC code path needs it; the
# stock OpenSSL path doesn't).
BINDGEN_VERSION := 0.73.2

# ---- paths ---------------------------------------------------------------

WASI_SDK_PATH   ?= /opt/wasi-sdk
WASI_SYSROOT    := $(WASI_SDK_PATH)/share/wasi-sysroot
# Shared-libc sysroot — libc.so + crt1.o etc. live here. We point the
# wheel link at this instead of the static libc.a so cargo's cdylib
# imports malloc/free/realloc from env (resolved to libc.so at
# composition time) rather than statically linking wasi-libc-static's
# dlmalloc, which would give the wheel its own private heap and
# corrupt libpython's pymalloc-allocated structs.
WASI_SYSROOT_SHARED := $(WASI_SYSROOT)/lib/wasm32-wasip2

# The wasm CPython we cross-build against. Produced by sibling
# ../cpython — see the `cpython` phony below for the recursive
# `make -C ../cpython` that builds it on demand, under
# $(HOME)/cargo-target/ (paths in ../python.mk).
CPYTHON_DIR       := $(THIS_DIR)../cpython
ABI3_WHEEL        := 1
include $(THIS_DIR)../python.mk

# The build + toolchain trees include tarball extracts and symlinks
# that `tar` populates with utime() calls. virtiofs (this dev
# container's workspace mount) blocks utime, so those dirs live under
# $HOME. Cache (curl downloads) and out (the final wheel) stay
# in-workspace where the user can see them.
WORKDIR       ?= $(HOME)/.cache/particle/wheels-cryptography/$(SDK_ID)
TOOLCHAIN_DIR := $(WORKDIR)/toolchain
BUILD_DIR     := $(WORKDIR)/build
CACHE_DIR     := $(THIS_DIR).cache
OUT_DIR       := $(THIS_DIR)out

# Tooling we install locally. PATH-injection happens once in the
# recipes — having explicit absolute paths avoids surprises from
# shell PATH inheritance.
# maturin and bindgen install into per-version roots, so bumping either
# pin installs the new one (their rules are order-only).
TOOLCHAIN_BIN := $(TOOLCHAIN_DIR)/bin
MATURIN_ROOT  := $(TOOLCHAIN_DIR)/maturin-$(MATURIN_VERSION)
BINDGEN_ROOT  := $(TOOLCHAIN_DIR)/bindgen-$(BINDGEN_VERSION)
MATURIN       := $(MATURIN_ROOT)/bin/maturin
CMAKE         := $(TOOLCHAIN_BIN)/cmake
BINDGEN       := $(BINDGEN_ROOT)/bin/bindgen

# Host venv (on BUILD_PYTHON, ../python.mk) plus cffi + setuptools — needed to run
# cryptography-cffi's build.rs (it invokes _cffi_src/build_openssl.py
# to generate the cffi shim's C source). Different from the wasm
# CPython we cross-compile *against* — that lives at CPYTHON_WASI_DIR.
HOST_PYVENV     := $(TOOLCHAIN_DIR)/pyvenv
HOST_PYTHON     := $(HOST_PYVENV)/bin/python

# Source trees (extracted from tarballs into .build/src).
CRYPTOGRAPHY_SRC := $(BUILD_DIR)/src/cryptography-$(CRYPTOGRAPHY_VERSION)
AWS_LC_SRC       := $(BUILD_DIR)/src/aws-lc-$(AWS_LC_REV)

# Cached tarballs (survive `make clean`; keyed by upstream version).
CRYPTOGRAPHY_TARBALL := $(CACHE_DIR)/cryptography-$(CRYPTOGRAPHY_VERSION).tar.gz
AWS_LC_TARBALL       := $(CACHE_DIR)/aws-lc-$(AWS_LC_REV).tar.gz

# AWS-LC build dir + artifacts the cryptography crate will link against.
# Per-revision, so bumping AWS_LC_REV rebuilds (the rule is order-only).
AWS_LC_BUILD     := $(BUILD_DIR)/aws-lc-$(AWS_LC_REV)-build
AWS_LC_PREFIX    := $(BUILD_DIR)/aws-lc-$(AWS_LC_REV)-install
AWS_LC_LIBCRYPTO := $(AWS_LC_PREFIX)/lib/libcrypto.a
AWS_LC_LIBSSL    := $(AWS_LC_PREFIX)/lib/libssl.a

# Final output. Maturin's own filename is cp3XX-abi3-wasi_0_0_0_wasm32;
# we retag it to wasi_wasm32 after the build (see the recipe for
# $(WHEEL_OUT)), the platform tag particle and the other wheels use.
WHEEL_OUT := $(OUT_DIR)/cryptography-$(CRYPTOGRAPHY_VERSION)-$(PY_TAG)-abi3-wasi_wasm32.whl

# Detect host arch for the cmake tarball — kitware ships per-arch.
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

# ---- phony entry points --------------------------------------------------

.PHONY: all toolchain aws-lc wheel clean check-host-deps

all: wheel

check-host-deps:
	@command -v cargo >/dev/null || { echo "ERROR: cargo not on PATH"; exit 1; }
	@command -v curl  >/dev/null || { echo "ERROR: curl not on PATH";  exit 1; }
	@command -v tar   >/dev/null || { echo "ERROR: tar not on PATH";   exit 1; }
	@command -v uv    >/dev/null || { echo "ERROR: uv not on PATH (needed for the host venv that drives cryptography's cffi codegen)"; exit 1; }
	@test -d $(WASI_SDK_PATH)    || { echo "ERROR: WASI_SDK_PATH=$(WASI_SDK_PATH) missing"; exit 1; }

# CPython is built by ../cpython on demand. Phony so each invocation
# re-enters that Makefile (which has its own up-to-date check); the
# first call from a fresh checkout populates $(CPYTHON_LIB) and
# $(CPYTHON_INCLUDE), subsequent ones are near-instant.
.PHONY: cpython
cpython:
	$(MAKE) -C $(CPYTHON_DIR) PYTHON=$(PYTHON)

# =============================================================================
# Stage 1: toolchain bootstrap
# =============================================================================

toolchain: $(MATURIN) $(CMAKE) $(BINDGEN) $(HOST_PYTHON)

# Host CPython venv: cryptography-cffi's build.rs runs
# _cffi_src/build_openssl.py via `python3`, which needs cffi +
# setuptools. uv ships a managed Python on this box; we put a venv on
# top with just those two packages.
$(HOST_PYTHON): | check-host-deps cpython
	@mkdir -p $(TOOLCHAIN_DIR)
	uv venv --python $(BUILD_PYTHON) $(HOST_PYVENV)
	uv pip install --python $(HOST_PYTHON) cffi setuptools wheel

# Pin maturin via `cargo install --root` — installs into our own
# toolchain dir, doesn't pollute $CARGO_HOME/bin.
$(MATURIN): | check-host-deps
	@mkdir -p $(TOOLCHAIN_DIR)
	cargo install --root $(MATURIN_ROOT) --locked maturin@$(MATURIN_VERSION)

# Same pattern for bindgen-cli; openssl-sys's AWS-LC binding-gen path
# shells out to a `bindgen` binary at build time. We point it at the
# right sysroot via the BINDGEN_EXTRA_CLANG_ARGS_wasm32_wasip2 env
# var (set on the maturin invocation below) — that env var propagates
# through cargo → openssl-sys's build script → bindgen, and bindgen
# appends its value to the clang invocation, which is exactly what
# makes libclang resolve <stdint.h> against wasi-libc instead of
# falling back to the host's /usr/include.
$(BINDGEN): | check-host-deps
	@mkdir -p $(TOOLCHAIN_DIR)
	cargo install --root $(BINDGEN_ROOT) --locked bindgen-cli@$(BINDGEN_VERSION)

# CMake binary release from Kitware. The tarball ships a portable
# self-contained tree; we extract directly into .toolchain/ so the
# `cmake` symlink lands in $(TOOLCHAIN_BIN).
$(CMAKE_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(CMAKE_TARBALL_URL)
	mv $@.tmp $@

# Order-only on the tarball: when $(CMAKE) is restored from cache, we
# don't want a missing tarball (which lives in the in-tree, uncached
# .cache/) to drag us back through download + re-extract.
$(CMAKE): | $(CMAKE_TARBALL)
	@mkdir -p $(TOOLCHAIN_BIN)
	@# Strip leading cmake-X.Y.Z-arch/ so the contents land in TOOLCHAIN_DIR.
	tar -xzf $(CMAKE_TARBALL) -C $(TOOLCHAIN_DIR) --strip-components=1
	@test -x $@ || (echo "cmake tarball didn't ship bin/cmake at $@"; exit 1)
	@$@ --version | head -1

# =============================================================================
# Stage 2: AWS-LC cross-build (wasm32-wasip2 static libs)
# =============================================================================

aws-lc: $(AWS_LC_LIBCRYPTO)

$(AWS_LC_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(AWS_LC_TARBALL_URL)
	mv $@.tmp $@

$(AWS_LC_SRC)/CMakeLists.txt: $(AWS_LC_TARBALL) $(wildcard $(THIS_DIR)patches-aws-lc/*.patch)
	@mkdir -p $(BUILD_DIR)/src
	rm -rf $(AWS_LC_SRC)
	tar -xzf $(AWS_LC_TARBALL) -C $(BUILD_DIR)/src
	@# Tarball directory name is `aws-lc-<rev-without-leading-v>`;
	@# rename to our consistent path.
	mv $(BUILD_DIR)/src/aws-lc-$(patsubst v%,%,$(AWS_LC_REV)) $(AWS_LC_SRC)
	@for p in $(wildcard $(THIS_DIR)patches-aws-lc/*.patch); do \
	    echo "  applying $$p"; \
	    (cd $(AWS_LC_SRC) && patch -p1 --no-backup-if-mismatch < $$p) || exit 1; \
	done
	touch $@

# Configure + build. WASI SDK ships wasi-sdk-p2.cmake which sets CC,
# AR, RANLIB, sysroot, and the right cmake CMAKE_SYSTEM_NAME so
# find_package / try_compile work cross-compiled. The DISABLE_* flags
# below skip subprojects that need a host Perl/Go (which we have
# neither in the sandbox nor want as dependencies).
# AWS-LC's include/openssl/target.h sets OPENSSL_NO_SOCK, OPENSSL_NO_TTY and
# no-threads itself on WASI (since v5), so it needs no patches here and we
# must not define those (-Werror,-Wmacro-redefined). patches-aws-lc/ is
# still applied if it has any.
# AWS-LC builds with -Werror, and wasi-sdk 35's clang (LLVM 23) warns
# -Wunused-but-set-global on some of its globals (crypto/ube); a
# -Wno-error=... wins over -Werror whatever the order, so it stays a
# warning.
# Order-only prereqs: when libcrypto.a is restored from cache we don't
# need to re-extract AWS-LC sources or re-run CMake.
$(AWS_LC_LIBCRYPTO): | $(AWS_LC_SRC)/CMakeLists.txt $(CMAKE)
	@mkdir -p $(AWS_LC_BUILD) $(AWS_LC_PREFIX)
	cd $(AWS_LC_BUILD) && $(CMAKE) $(AWS_LC_SRC) \
	    -DCMAKE_TOOLCHAIN_FILE=$(WASI_SDK_PATH)/share/cmake/wasi-sdk-p2.cmake \
	    -DCMAKE_INSTALL_PREFIX=$(AWS_LC_PREFIX) \
	    -DCMAKE_BUILD_TYPE=Release \
	    -DBUILD_SHARED_LIBS=OFF \
	    -DBUILD_TESTING=OFF \
	    -DBUILD_TOOL=OFF \
	    -DDISABLE_PERL=ON \
	    -DDISABLE_GO=ON \
	    -DOPENSSL_NO_ASM=ON \
	    -DCMAKE_C_FLAGS='-fPIC -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS -Wno-error=unused-but-set-global'
	$(CMAKE) --build $(AWS_LC_BUILD) --parallel
	$(CMAKE) --install $(AWS_LC_BUILD)
	@printf '✓  aws-lc: '; ls -lh $@ | awk '{print $$5"  "$$NF}'

# =============================================================================
# Stage 3: cryptography wheel
# =============================================================================

# PyO3 cross-config, generated (pyo3-config, ../python.mk). abi3=false
# there describes the interpreter; the crate's own abi3 feature still
# limits the module to the stable ABI.
PYO3_CONFIG_FILE_ABS := $(BUILD_DIR)/pyo3-wasm-cpython$(PY_NODOT).txt

$(PYO3_CONFIG_FILE_ABS): $(THIS_DIR)../python.mk
	$(call pyo3-config,$@)

# ---- debug symbols (DEBUG=1) --------------------------------------------
# `make DEBUG=1` builds the wheel with DWARF (-C debuginfo=2 for the Rust
# crate, -g for cryptography's cffi C shim) while keeping --release
# optimization, and never strips, so it can be debugged at source level in a
# DWARF-aware wasm engine. cargo treats RUSTFLAGS as part of the build
# fingerprint, so a DEBUG toggle re-triggers a rebuild on its own (no stamp
# needed). AWS-LC stays at release (rebuilding it is expensive and it's not
# the code under debug). The wheel keeps its normal filename, so a DEBUG
# build OVERWRITES the release wheel in out/ — rebuild without DEBUG before
# the root `make` collects into dist/.
DEBUG ?=
DEBUG_CFLAGS    := $(if $(DEBUG),-g,)
DEBUG_RUSTFLAGS := $(if $(DEBUG),-C debuginfo=2,)

wheel: $(WHEEL_OUT)

$(CRYPTOGRAPHY_TARBALL): | check-host-deps
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(CRYPTOGRAPHY_SDIST_URL)
	mv $@.tmp $@

$(CRYPTOGRAPHY_SRC)/pyproject.toml: $(CRYPTOGRAPHY_TARBALL)
	@mkdir -p $(BUILD_DIR)/src
	rm -rf $(CRYPTOGRAPHY_SRC)
	tar -xzf $(CRYPTOGRAPHY_TARBALL) -C $(BUILD_DIR)/src
	touch $@

# Patches against the cryptography sdist tree live in
# patches-cryptography/; each is `patch -p1` applied:
#   0001-cffi-aws-lc-without-sockets.patch — AWS-LC v5 sets
#     OPENSSL_NO_SOCK itself on WASI and then declares neither BIO_ADDR
#     nor SSL_set_fd, which the cffi bindings use: define BIO_ADDR as for
#     LibreSSL, and stub SSL_set_fd to fail (no socket to attach).
# The cffi build.rs patch we used to carry (it read the *host* Python's
# include dir, whose LONG_BIT=64 trips pyport.h on 32-bit wasm) is
# upstream: build.rs derives the include dir from PYO3_CROSS_LIB_DIR. We
# set that below to the wasm CPython's install/lib/pythonX.Y, so build.rs
# uses install/include/pythonX.Y.
#
# Re-extract first, so a changed patch applies to a clean tree rather than
# on top of its old version (this also drops cargo's target/ in the tree).
$(BUILD_DIR)/.patched: $(CRYPTOGRAPHY_SRC)/pyproject.toml $(wildcard $(THIS_DIR)patches-cryptography/*.patch)
	rm -rf $(CRYPTOGRAPHY_SRC)
	tar -xzf $(CRYPTOGRAPHY_TARBALL) -C $(BUILD_DIR)/src
	@for p in $(wildcard $(THIS_DIR)patches-cryptography/*.patch); do \
	    echo "  applying $$p"; \
	    (cd $(CRYPTOGRAPHY_SRC) && patch -p1 --no-backup-if-mismatch < $$p) || exit 1; \
	done
	touch $@

$(WHEEL_OUT): $(THIS_DIR)add-licenses.py $(BUILD_DIR)/.patched $(AWS_LC_LIBCRYPTO) $(MATURIN) $(BINDGEN) $(HOST_PYTHON) $(PYO3_CONFIG_FILE_ABS) | cpython
	@mkdir -p $(OUT_DIR)
	cd $(CRYPTOGRAPHY_SRC) && \
	  PATH=$(MATURIN_ROOT)/bin:$(BINDGEN_ROOT)/bin:$(TOOLCHAIN_BIN):$$PATH \
	  PYO3_CONFIG_FILE=$(PYO3_CONFIG_FILE_ABS) \
	  PYO3_CROSS=1 \
	  PYO3_PYTHON=$(HOST_PYTHON) \
	  PYO3_CROSS_LIB_DIR=$(CPYTHON_WASI_DIR)/install/lib/python$(PYTHON) \
	  AWS_LC_INSTALL_DIR=$(AWS_LC_PREFIX) \
	  OPENSSL_DIR=$(AWS_LC_PREFIX) \
	  OPENSSL_LIB_DIR=$(AWS_LC_PREFIX)/lib \
	  OPENSSL_INCLUDE_DIR=$(AWS_LC_PREFIX)/include \
	  OPENSSL_STATIC=1 \
	  WASI_SYSROOT=$(WASI_SYSROOT) \
	  BINDGEN_EXTRA_CLANG_ARGS_wasm32_wasip2='--sysroot=$(WASI_SYSROOT)' \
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
	    --out $(OUT_DIR)
	@# Maturin (1.10+) tags its output for the wasi platform as
	@# cp3XX-abi3-wasi_0_0_0_wasm32; particle (like the rest of this repo)
	@# uses wasi_wasm32, so retag. `wheel tags --remove` drops the original.
	$(HOST_PYTHON) -m wheel tags --remove --platform-tag wasi_wasm32 \
	  $(OUT_DIR)/cryptography-$(CRYPTOGRAPHY_VERSION)-$(PY_TAG)-abi3-wasi_0_0_0_wasm32.whl
	@# AWS-LC is linked into the module, so its license, NOTICE and the
	@# license of its fiat code go in the wheel too: unpack, add, repack
	@# (wheel pack regenerates RECORD).
	rm -rf $(BUILD_DIR)/wheel-unpack
	$(HOST_PYTHON) -m wheel unpack -d $(BUILD_DIR)/wheel-unpack $@
	$(HOST_PYTHON) $(THIS_DIR)add-licenses.py \
	  $(BUILD_DIR)/wheel-unpack/cryptography-$(CRYPTOGRAPHY_VERSION)/cryptography-$(CRYPTOGRAPHY_VERSION).dist-info \
	  aws-lc $(AWS_LC_SRC)/LICENSE $(AWS_LC_SRC)/NOTICE
	$(HOST_PYTHON) $(THIS_DIR)add-licenses.py \
	  $(BUILD_DIR)/wheel-unpack/cryptography-$(CRYPTOGRAPHY_VERSION)/cryptography-$(CRYPTOGRAPHY_VERSION).dist-info \
	  aws-lc/fiat $(AWS_LC_SRC)/third_party/fiat/LICENSE
	$(HOST_PYTHON) -m wheel pack -d $(OUT_DIR) $(BUILD_DIR)/wheel-unpack/cryptography-$(CRYPTOGRAPHY_VERSION)
	@printf '✓  wheel: '; ls -lh $@ | awk '{print $$5"  "$$NF}'

# =============================================================================
# clean
# =============================================================================

clean:
	rm -rf $(WORKDIR) $(OUT_DIR)
	@echo "kept: $(CACHE_DIR) (tarballs, keyed on upstream version)"
