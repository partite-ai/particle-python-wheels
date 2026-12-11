# wheels/cpython/Makefile — wasi cross-build of CPython, for each Python
# version the wheels target (see ../python.mk).
#
#   make                  build $(PYTHON) (the newest by default)
#   make PYTHON=3.14      build 3.14
#   make clean            wipe $(PYTHON)'s build tree; keep tarballs
#
# Produces, in $(CPYTHON_BUILD_DIR) ($(HOME)/cargo-target/cpython-<id>):
#   $(CPYTHON_LIB)        libpython<minor>.so
#   $(CPYTHON_INCLUDE)    CPython headers
#   $(CPYTHON_SYSCONFIG_DIR)/_sysconfigdata_*  the target's sysconfig
#   $(BUILD_PYTHON)       a native interpreter of the same version
#
# Build inputs are fetched from upstream: CPython's source (see
# ../python.mk), zlib and sqlite (static libs, into deps/).
#
# This mirrors the CPython build in the particle repo's Makefile (the
# Python runtime the wheels are loaded into); keep the two in step.

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

WASI_SDK_PATH       ?= /opt/wasi-sdk
WASI_SYSROOT        := $(WASI_SDK_PATH)/share/wasi-sysroot
WASI_SYSROOT_SHARED := $(WASI_SYSROOT)/lib/wasm32-wasip2

include $(THIS_DIR)../python.mk

ZLIB_VERSION   := 1.3.1
SQLITE_VERSION := 3510200
SQLITE_YEAR    := 2026

# Cache + build trees live under $HOME (not the workspace) because the
# CPython / autotools builds write through utime() during install,
# which virtiofs in the dev container blocks. Cache holds downloaded
# tarballs; CPYTHON_BUILD_DIR holds extracted sources + builddirs.
CACHE_DIR   := $(HOME)/.cache/particle/cpython-build
PYBUILD_DIR := $(CPYTHON_BUILD_DIR)

CPYTHON_TARBALL := $(CACHE_DIR)/$(notdir $(PYTHON_$(PYTHON)_URL))
ZLIB_TARBALL    := $(CACHE_DIR)/zlib-$(ZLIB_VERSION).tar.gz
SQLITE_TARBALL  := $(CACHE_DIR)/sqlite-autoconf-$(SQLITE_VERSION).tar.gz

CPYTHON_SRC      := $(PYBUILD_DIR)/cpython
ZLIB_SRC         := $(PYBUILD_DIR)/zlib-$(ZLIB_VERSION)
SQLITE_SRC       := $(PYBUILD_DIR)/sqlite-autoconf-$(SQLITE_VERSION)
CPYTHON_DEPS_DIR := $(CPYTHON_WASI_DIR)/deps
PYTHON_LIB_A     := $(CPYTHON_WASI_DIR)/libpython$(PYTHON).a

# The native build's interpreter, run in place, as the cross-build's
# build Python. CPython names it python.exe on a case-insensitive
# filesystem (macOS by default) so it can't collide with the Python/
# source dir; host-python is a wrapper that hides which one we got.
HOST_PYTHON := $(CPYTHON_NATIVE_DIR)/host-python

# sha256 of a file, on Linux (sha256sum) or macOS (shasum).
SHA256 = $$( { command -v sha256sum >/dev/null && sha256sum $(1) || shasum -a 256 $(1); } | awk '{print $$1}')

# Cross-build flags for the static deps (zlib, sqlite) we link into
# libpython. wasi-emulated-signal is needed because zlib's
# build assumes raise() / sigaction(); wasi-emulated-process-clocks
# similarly papers over sqlite's gettimeofday paths.
DEPS_CFLAGS    := --target=wasm32-wasip2 --sysroot=$(WASI_SYSROOT) -D_WASI_EMULATED_SIGNAL -fPIC
DEPS_LDFLAGS   := --target=wasm32-wasip2 --sysroot=$(WASI_SYSROOT) -L$(WASI_SYSROOT)/lib -lwasi-emulated-signal
SQLITE_CFLAGS  := --target=wasm32-wasip2 --sysroot=$(WASI_SYSROOT) -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_PROCESS_CLOCKS -fPIC -O2 -DSQLITE_OMIT_WAL -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_OMIT_LOCALTIME -DSQLITE_OMIT_RANDOMNESS -DSQLITE_OMIT_SHARED_CACHE
SQLITE_LDFLAGS := --target=wasm32-wasip2 --sysroot=$(WASI_SYSROOT) -L$(WASI_SYSROOT)/lib

.PHONY: all clean host-python
all: $(CPYTHON_LIB) $(BUILD_PYTHON)
	@printf '✓  '; ls -lh $(CPYTHON_LIB) | awk '{print $$5"  "$$NF}'

host-python: $(BUILD_PYTHON)

# ---- source downloads (cached) ----

$(CPYTHON_TARBALL):
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp $(PYTHON_$(PYTHON)_URL)
	@got=$(call SHA256,$@.tmp); [ "$$got" = '$(PYTHON_$(PYTHON)_SHA256)' ] || { \
	  echo "$(notdir $@): sha256 $$got, expected $(PYTHON_$(PYTHON)_SHA256)" >&2; rm -f $@.tmp; exit 1; }
	mv $@.tmp $@

$(ZLIB_TARBALL):
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp \
	  https://github.com/madler/zlib/releases/download/v$(ZLIB_VERSION)/zlib-$(ZLIB_VERSION).tar.gz
	mv $@.tmp $@

$(SQLITE_TARBALL):
	@mkdir -p $(CACHE_DIR)
	curl -fsSL -o $@.tmp \
	  https://sqlite.org/$(SQLITE_YEAR)/sqlite-autoconf-$(SQLITE_VERSION).tar.gz
	mv $@.tmp $@

# ---- extract ----

$(CPYTHON_SRC)/configure: $(CPYTHON_TARBALL)
	@mkdir -p $(PYBUILD_DIR)
	rm -rf $(CPYTHON_SRC) $(PYBUILD_DIR)/$(PYTHON_$(PYTHON)_SRCDIR)
	tar -xzf $(CPYTHON_TARBALL) -C $(PYBUILD_DIR)
	mv $(PYBUILD_DIR)/$(PYTHON_$(PYTHON)_SRCDIR) $(CPYTHON_SRC)
	touch $@

$(ZLIB_SRC)/configure: $(ZLIB_TARBALL)
	@mkdir -p $(PYBUILD_DIR)
	rm -rf $(ZLIB_SRC)
	tar -xzf $(ZLIB_TARBALL) -C $(PYBUILD_DIR)
	touch $@

$(SQLITE_SRC)/configure: $(SQLITE_TARBALL)
	@mkdir -p $(PYBUILD_DIR)
	rm -rf $(SQLITE_SRC)
	tar -xzf $(SQLITE_TARBALL) -C $(PYBUILD_DIR)
	touch $@

# ---- native host Python (build interpreter for the cross-build) ----

$(HOST_PYTHON): $(CPYTHON_SRC)/configure
	@mkdir -p $(CPYTHON_NATIVE_DIR)
	cd $(CPYTHON_NATIVE_DIR) && ../../configure --prefix=$(CPYTHON_NATIVE_DIR)/install
	$(MAKE) -C $(CPYTHON_NATIVE_DIR)
	@set -e; exe=python; [ -f $(CPYTHON_NATIVE_DIR)/python.exe ] && exe=python.exe; \
	  printf '#!/bin/sh\nexec "%s/%s" "$$@"\n' '$(CPYTHON_NATIVE_DIR)' $$exe > $@.tmp; \
	  chmod +x $@.tmp; mv $@.tmp $@

# The same interpreter, installed, for the wheels' build tools: see
# BUILD_PYTHON in ../python.mk. altinstall: no unversioned python3.
$(BUILD_PYTHON): $(HOST_PYTHON)
	$(MAKE) -C $(CPYTHON_NATIVE_DIR) altinstall
	@test -x $@

# ---- zlib (static, into wasi deps dir) ----
#
# CHOST keeps zlib's configure from detecting the build machine (on
# macOS it would switch to Apple's libtool as the archiver).

$(CPYTHON_DEPS_DIR)/lib/libz.a: $(ZLIB_SRC)/configure $(CPYTHON_SRC)/configure
	@mkdir -p $(CPYTHON_DEPS_DIR)
	cd $(ZLIB_SRC) && \
	  CHOST=wasm32-wasi \
	  AR=$(WASI_SDK_PATH)/bin/ar \
	  CC=$(WASI_SDK_PATH)/bin/clang \
	  RANLIB=$(WASI_SDK_PATH)/bin/ranlib \
	  CFLAGS='$(DEPS_CFLAGS)' \
	  LDFLAGS='$(DEPS_LDFLAGS)' \
	  ./configure --static --prefix=$(CPYTHON_DEPS_DIR)
	$(MAKE) -C $(ZLIB_SRC) \
	  AR=$(WASI_SDK_PATH)/bin/ar \
	  ARFLAGS=rcs \
	  CC=$(WASI_SDK_PATH)/bin/clang \
	  RANLIB=$(WASI_SDK_PATH)/bin/ranlib \
	  CFLAGS='$(DEPS_CFLAGS)' \
	  LDFLAGS='$(DEPS_LDFLAGS)' \
	  static install

# ---- sqlite (static, into wasi deps dir) ----

$(CPYTHON_DEPS_DIR)/lib/libsqlite3.a: $(SQLITE_SRC)/configure $(CPYTHON_SRC)/configure
	@mkdir -p $(CPYTHON_DEPS_DIR)/lib $(CPYTHON_DEPS_DIR)/include
	cd $(SQLITE_SRC) && \
	  AR=$(WASI_SDK_PATH)/bin/ar \
	  CC=$(WASI_SDK_PATH)/bin/clang \
	  RANLIB=$(WASI_SDK_PATH)/bin/ranlib \
	  CFLAGS='$(SQLITE_CFLAGS)' \
	  LDFLAGS='$(SQLITE_LDFLAGS)' \
	  ./configure --host=wasm32-wasi --prefix=$(CPYTHON_DEPS_DIR) \
	    --disable-shared --enable-static \
	    --disable-readline --disable-threadsafe --disable-load-extension
	$(MAKE) -C $(SQLITE_SRC) \
	  AR=$(WASI_SDK_PATH)/bin/ar \
	  ARFLAGS=rcs \
	  CC=$(WASI_SDK_PATH)/bin/clang \
	  RANLIB=$(WASI_SDK_PATH)/bin/ranlib \
	  CFLAGS='$(SQLITE_CFLAGS)' \
	  libsqlite3.a
	cp $(SQLITE_SRC)/libsqlite3.a $@
	cp $(SQLITE_SRC)/sqlite3.h $(CPYTHON_DEPS_DIR)/include/sqlite3.h
	@if [ -f $(SQLITE_SRC)/sqlite3ext.h ]; then \
	   cp $(SQLITE_SRC)/sqlite3ext.h $(CPYTHON_DEPS_DIR)/include/sqlite3ext.h; \
	 fi

# ---- CPython wasi cross-build ----
#
# Setup.local is written AFTER configure but BEFORE make, matching
# build.rs ordering. The `_sqlite3` line lists the extension's source
# files because configure won't auto-wire them when cross-compiling.

$(PYTHON_LIB_A): \
    $(CPYTHON_SRC)/configure \
    $(HOST_PYTHON) \
    $(CPYTHON_DEPS_DIR)/lib/libz.a \
    $(CPYTHON_DEPS_DIR)/lib/libsqlite3.a
	@mkdir -p $(CPYTHON_WASI_DIR)
	cd $(CPYTHON_WASI_DIR) && \
	  CONFIG_SITE=../../$(PYTHON_$(PYTHON)_CONFIG_SITE) \
	  $(PYTHON_$(PYTHON)_ENV) \
	  WASI_SDK_PATH=$(WASI_SDK_PATH) \
	  CFLAGS='--target=wasm32-wasip2 -fPIC -I$(CPYTHON_DEPS_DIR)/include' \
	  LDFLAGS='--target=wasm32-wasip2 -L$(CPYTHON_DEPS_DIR)/lib' \
	  ../../Tools/wasm/wasi-env ../../configure -C \
	    --host=wasm32-unknown-wasip2 \
	    --build=$$(../../config.guess) \
	    --with-build-python=$(HOST_PYTHON) \
	    --prefix=$(CPYTHON_WASI_DIR)/install \
	    --disable-test-modules \
	    --enable-ipv6 \
	    $(PYTHON_$(PYTHON)_CONFIGURE)
	@mkdir -p $(CPYTHON_WASI_DIR)/Modules
	@printf '%s\n' '_sqlite3 _sqlite/blob.c _sqlite/connection.c _sqlite/cursor.c _sqlite/microprotocols.c _sqlite/module.c _sqlite/prepare_protocol.c _sqlite/row.c _sqlite/statement.c _sqlite/util.c -I$(CPYTHON_DEPS_DIR)/include -L$(CPYTHON_DEPS_DIR)/lib -lsqlite3' \
	  > $(CPYTHON_WASI_DIR)/Modules/Setup.local
	$(MAKE) -C $(CPYTHON_WASI_DIR) build_all install

# ---- libpython<minor>.so (hand-linked, --whole-archive) ----

$(CPYTHON_LIB): $(PYTHON_LIB_A)
	$(WASI_SDK_PATH)/bin/clang \
	  --target=wasm32-wasip2 -shared -o $@ \
	  -Wl,--whole-archive $(PYTHON_LIB_A) -Wl,--no-whole-archive \
	  $(CPYTHON_WASI_DIR)/Modules/_hacl/libHacl_HMAC.a \
	  $(CPYTHON_WASI_DIR)/Modules/_hacl/libHacl_Hash_BLAKE2.a \
	  $(CPYTHON_WASI_DIR)/Modules/_hacl/libHacl_Hash_MD5.a \
	  $(CPYTHON_WASI_DIR)/Modules/_hacl/libHacl_Hash_SHA1.a \
	  $(CPYTHON_WASI_DIR)/Modules/_hacl/libHacl_Hash_SHA2.a \
	  $(CPYTHON_WASI_DIR)/Modules/_hacl/libHacl_Hash_SHA3.a \
	  $(CPYTHON_WASI_DIR)/Modules/_decimal/libmpdec/libmpdec.a \
	  $(CPYTHON_WASI_DIR)/Modules/expat/libexpat.a \
	  $(CPYTHON_DEPS_DIR)/lib/libz.a \
	  $(CPYTHON_DEPS_DIR)/lib/libsqlite3.a \
	  -lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-process-clocks -ldl

clean:
	rm -rf $(PYBUILD_DIR)
	@echo "kept: $(CACHE_DIR) (upstream tarballs)"
