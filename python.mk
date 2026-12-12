# python.mk — the Python versions the wheels are built for. Every
# subdir Makefile includes it (`include $(THIS_DIR)../python.mk`).
#
# A wheel with a C extension only loads on the Python minor version it
# was compiled for (cp314-cp314, cp315-cp315, ...), unless the extension
# limits itself to CPython's stable ABI (abi3). So every wheel here is
# built once per version in PYTHON_VERSIONS, except cryptography, whose
# extension really is abi3: it's built once, against the oldest version.
#
#   make -C regex                 build regex for the newest Python
#   make -C regex PYTHON=3.14     ... for Python 3.14
#   make                          (root) every wheel, every version
#
# Adding a version: add a PYTHON_<minor>_* block and append the minor to
# PYTHON_VERSIONS. Check that the new source's Platforms/WASI/config.toml
# still names the wasi-sdk the toolchain installs.

PYTHON_VERSIONS := 3.14 3.15
PYTHON          ?= $(lastword $(PYTHON_VERSIONS))
# The version an abi3 wheel is built against: its floor. A Makefile that
# builds one sets ABI3_WHEEL := 1 before including this file, and gets
# PYTHON = ABI3_PYTHON whatever the caller passed.
ABI3_PYTHON     := $(firstword $(PYTHON_VERSIONS))
ifdef ABI3_WHEEL
override PYTHON := $(ABI3_PYTHON)
endif

# Per version:
#   _VERSION      the CPython release (or fork revision's version)
#   _URL/_SHA256  the source tarball, and _SRCDIR its top directory
#   _BUILD_ID     names the build tree, $(HOME)/cargo-target/cpython-<id>
#   _CONFIG_SITE  configure's site file, relative to the source tree
#   _CONFIGURE    extra configure flags; _ENV, extra configure env

# 3.15: stock CPython. WASI dynamic linking (for extension modules'
# dlopen) is upstream as of 3.15. configure insists on a HOSTRUNNER when
# cross-compiling to WASI; nothing here runs the wasm interpreter, so
# wasmtime needn't be installed. --without-system-libmpdec builds
# _decimal against the bundled libmpdec.
PYTHON_3.15_VERSION     := 3.15.3
PYTHON_3.15_URL         := https://www.python.org/ftp/python/3.15.3/Python-3.15.3.tgz
PYTHON_3.15_SHA256      := c2ff884704a084b8c9ef7b63f4ab2f1c533901fad36be52cfac6835be8e6baf6
PYTHON_3.15_SRCDIR      := Python-3.15.3
PYTHON_3.15_BUILD_ID    := 3.15.3
PYTHON_3.15_CONFIG_SITE := Platforms/WASI/config.site-wasm32-wasi
PYTHON_3.15_CONFIGURE   := --enable-wasm-dynamic-linking --without-system-libmpdec
PYTHON_3.15_ENV         := HOSTRUNNER=wasmtime

# 3.14: dicej's fork, which adds the WASI dynamic linking 3.14 lacks.
PYTHON_3.14_REV         := 0e13686da8bb881b059d35e23c32bcd2e6440099
PYTHON_3.14_VERSION     := 3.14.0
PYTHON_3.14_URL         := https://github.com/dicej/cpython/archive/$(PYTHON_3.14_REV).tar.gz
PYTHON_3.14_SHA256      := 8d42591ce8bed8a873ff7165fea6dfa46309ca32bd5cd8d5fc1b639d59c49a2f
PYTHON_3.14_SRCDIR      := cpython-$(PYTHON_3.14_REV)
PYTHON_3.14_BUILD_ID    := $(PYTHON_3.14_REV)
PYTHON_3.14_CONFIG_SITE := Tools/wasm/wasi/config.site-wasm32-wasi
PYTHON_3.14_CONFIGURE   :=
PYTHON_3.14_ENV         :=

ifeq ($(PYTHON_$(PYTHON)_VERSION),)
$(error PYTHON=$(PYTHON): no such Python version (have: $(PYTHON_VERSIONS)))
endif

# Wheel naming for $(PYTHON).
PY_NODOT   := $(subst .,,$(PYTHON))
PY_TAG     := cp$(PY_NODOT)
WHEEL_TAG  := $(PY_TAG)-$(PY_TAG)-wasi_wasm32
EXT_SUFFIX := .cpython-$(PY_NODOT)-wasm32-wasi.so

# The wasi-sdk major version, from its VERSION file. Build trees are
# named by it (SDK_ID), so a wasi-sdk bump rebuilds everything rather
# than reusing objects compiled by the old SDK.
WASI_SDK_PATH    ?= /opt/wasi-sdk
WASI_SDK_VERSION := $(firstword $(subst ., ,$(firstword $(shell cat $(WASI_SDK_PATH)/VERSION 2>/dev/null))))
SDK_ID           := sdk$(WASI_SDK_VERSION)

# The wasm CPython build (../cpython) for $(PYTHON).
CPYTHON_BUILD_DIR      := $(HOME)/cargo-target/cpython-$(PYTHON_$(PYTHON)_BUILD_ID)-$(SDK_ID)
CPYTHON_NATIVE_DIR     := $(CPYTHON_BUILD_DIR)/cpython/builddir/build
CPYTHON_WASI_DIR       := $(CPYTHON_BUILD_DIR)/cpython/builddir/wasi
CPYTHON_INCLUDE        := $(CPYTHON_WASI_DIR)/install/include/python$(PYTHON)
CPYTHON_LIB            := $(CPYTHON_WASI_DIR)/libpython$(PYTHON).so
CPYTHON_SYSCONFIG_DIR  := $(CPYTHON_WASI_DIR)/install/lib/python$(PYTHON)
CPYTHON_SYSCONFIG_NAME := _sysconfigdata__wasi_wasm32-wasi

# A native interpreter of the same version, installed from the CPython
# build's own native (build-python) tree. Build tools that consult the
# running interpreter (meson-python, maturin, pybind11, Cython) get the
# target's version from it, and it needs no Python download.
# `make -C ../cpython host-python` installs it.
BUILD_PYTHON := $(CPYTHON_NATIVE_DIR)/install/bin/python$(PYTHON)

# A wheel's PyO3 cross-compilation config (PYO3_CONFIG_FILE), for the
# Rust wheels. $(call pyo3-config,<file>) writes it.
define pyo3-config
	@mkdir -p $(dir $(1))
	@printf '%s\n' \
	  'implementation=CPython' \
	  'version=$(PYTHON)' \
	  'shared=true' \
	  'abi3=false' \
	  'build_flags=' \
	  'suppress_build_script_link_lines=true' \
	  'ext_suffix=$(EXT_SUFFIX)' > $(1)
endef

# `make print-wheel` prints the path of the wheel a subdir builds (for
# the root Makefile's collection step). Kept from becoming the default
# goal: clearing .DEFAULT_GOAL makes the next target defined the default.
_python_mk_goal := $(.DEFAULT_GOAL)
.PHONY: print-wheel
print-wheel:
	@echo $(or $(WHEEL_OUT),$(WHEEL))
.DEFAULT_GOAL := $(_python_mk_goal)
