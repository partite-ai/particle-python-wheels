# Root Makefile — orchestrates the WASI Python-wheels build.
#
# Subdirectories each have their own self-contained Makefile:
#   cpython/         WASI cross-build of CPython (libpython + headers;
#                    consumed by the wheel builds, not a wheel itself).
#   libffi-wasi/     libffi static lib for wasm32-wasip2 (consumed by
#                    cffi, not a wheel itself).
#   cffi/            cffi wheel.
#   cryptography/    cryptography wheel (abi3: built once).
#   pydantic-core/   pydantic-core wheel.
#   regex/           regex wheel (mrab-regex).
#   pyyaml/          PyYAML wheel + libyaml.a cross-build.
#   duckdb/          DuckDB cross-build as libduckdb_static.a + headers
#                    for wasm32-wasip2. Supporting input, not a wheel.
#   duckdb-python/   duckdb wheel (abi3: built once).
#   numpy/, pandas/  numpy and pandas wheels.
#
# Python versions: python.mk lists them (PYTHON_VERSIONS). Every wheel
# but cryptography and duckdb is built once per version, since its
# extension only loads on the Python it was compiled for; those two are
# abi3, so one build serves them all. PYTHONS limits a build to some versions:
#
#   make PYTHONS=3.15
#
# This file:
#   1. Drives the sub-builds in dependency order, for each version.
#   2. Collects the produced wheels into ./dist/.
#   3. Emits a PEP 503 simple-repository index under ./dist/simple/.
#
# After a successful build, pip can install from the result via:
#
#   pip install \
#     --index-url file://$(pwd)/dist/simple/ \
#     cffi cryptography pydantic-core
#
# Targets:
#   make             # equivalent to `make all`
#   make all         # build everything, collect wheels, emit index
#   make wheels      # build wheels + copy into ./dist/  (no index)
#   make index       # (re)generate ./dist/simple/ from ./dist/*.whl
#   make <component> # build a single component (e.g. `make cffi`)
#   make clean       # rm -rf ./dist/ and recurse `clean` into subdirs
#   make docker-build [TARGET=duckdb-python] [ARGS='PYTHONS=3.15 LTO=full']
#                    # run `make $(TARGET) $(ARGS)` in a Linux container
#                    # with CI's toolchain (docker/Dockerfile)
#   make docker-shell  # a shell in that container
#
# Debug symbols: append DEBUG=1 to build a single wheel with DWARF (-g,
# no strip, optimization unchanged) for source-level debugging — e.g.
# `make duckdb-python DEBUG=1`. The flag propagates to the subdir build
# (it's a command-line variable). The debug wheel reuses the normal
# filename, so it OVERWRITES the release wheel in the subdir's out/;
# rebuild without DEBUG before `make wheels` collects into ./dist/.

THIS_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
include $(THIS_DIR)python.mk

PYTHONS ?= $(PYTHON_VERSIONS)

DIST_DIR  := $(THIS_DIR)dist
INDEX_DIR := $(DIST_DIR)/simple

CPYTHON_DIR       := $(THIS_DIR)cpython
LIBFFI_DIR        := $(THIS_DIR)libffi-wasi
CFFI_DIR          := $(THIS_DIR)cffi
CRYPTOGRAPHY_DIR  := $(THIS_DIR)cryptography
PYDANTIC_CORE_DIR := $(THIS_DIR)pydantic-core
REGEX_DIR         := $(THIS_DIR)regex
PYYAML_DIR        := $(THIS_DIR)pyyaml
DUCKDB_DIR        := $(THIS_DIR)duckdb
DUCKDB_PYTHON_DIR := $(THIS_DIR)duckdb-python
NUMPY_DIR         := $(THIS_DIR)numpy
PANDAS_DIR        := $(THIS_DIR)pandas

# The wheels built once per Python version.
PER_VERSION_DIRS := $(CFFI_DIR) $(PYDANTIC_CORE_DIR) $(REGEX_DIR) $(PYYAML_DIR) \
                    $(NUMPY_DIR) $(PANDAS_DIR)
# The abi3 wheels, built once (against python.mk's ABI3_PYTHON).
ABI3_DIRS := $(CRYPTOGRAPHY_DIR) $(DUCKDB_PYTHON_DIR)

# $(call each-python,<dir>): make <dir> once per version in PYTHONS.
each-python = set -e; for v in $(PYTHONS); do $(MAKE) -C $(1) PYTHON=$$v; done

# scripts/check-wheel-abi.py checks each collected wheel's modules
# against its tag. It runs on the native interpreter of the abi3 floor
# version, which the cryptography build always makes, against that
# version's stable ABI list.
ABI3_CPYTHON    := $(HOME)/cargo-target/cpython-$(PYTHON_$(ABI3_PYTHON)_BUILD_ID)-$(SDK_ID)/cpython
CHECK_PYTHON    := $(ABI3_CPYTHON)/builddir/build/install/bin/python$(ABI3_PYTHON)
STABLE_ABI_TOML := $(ABI3_CPYTHON)/Misc/stable_abi.toml

# sha256sum, or macOS's equivalent.
SHA256SUM := $(shell command -v sha256sum >/dev/null && echo sha256sum || echo 'shasum -a 256')

# ---- top-level entry points ---------------------------------------------

.PHONY: all wheels index clean \
        cpython libffi-wasi cffi cryptography pydantic-core regex pyyaml \
        duckdb duckdb-python numpy pandas

all: index

# Each component target just recurses into its subdir; the child
# Makefile is authoritative for up-to-date-ness, so making these
# phony means we always delegate the decision.
cpython:
	$(call each-python,$(CPYTHON_DIR))

libffi-wasi:
	$(MAKE) -C $(LIBFFI_DIR)

# cffi needs both the wasm CPython (headers) and our libffi port.
cffi: cpython libffi-wasi
	$(call each-python,$(CFFI_DIR))

# cryptography only needs the wasm CPython (libpython.so + headers);
# it brings its own AWS-LC + host-python cffi codegen. It's abi3, built
# once, against the oldest Python: its own Makefile builds that CPython.
cryptography:
	$(MAKE) -C $(CRYPTOGRAPHY_DIR)

# pydantic-core is pure Rust + PyO3 against the wasm CPython — no C deps,
# no host-python codegen.
pydantic-core: cpython
	$(call each-python,$(PYDANTIC_CORE_DIR))

# regex is a hand-compiled C extension against the wasm CPython —
# closest in shape to cffi (no setuptools, manual wheel assembly).
regex: cpython
	$(call each-python,$(REGEX_DIR))

# pyyaml builds libyaml.a (autotools, cross-compiled), runs Cython on
# _yaml.pyx, then compiles + links the resulting _yaml.c — heaviest of
# the hand-built wheels.
pyyaml: cpython
	$(call each-python,$(PYYAML_DIR))

# duckdb cross-builds the DuckDB C++ engine as libduckdb_static.a
# for wasm32-wasip2 (CMake + wasi-sdk; -fwasm-exceptions, threads off,
# extensions off). Phase 1 only — produces a supporting static lib +
# headers, not a wheel. No CPython dependency since the engine itself
# has no Python in it.
duckdb:
	$(MAKE) -C $(DUCKDB_DIR)

# duckdb-python builds the actual DuckDB Python wheel: it rebuilds core
# (with a reduced extension set) and cross-compiles the upstream
# nanobind binding against the wasm CPython. It's abi3, built once
# against the oldest Python; its Makefile builds that CPython and the
# numpy wheel whose C headers the binding compiles against (numpy,
# pandas and pyarrow stay optional at runtime). (Reuses ../duckdb's core
# tarball + patches but does its own core build, since the binding links
# CMake targets, not a prebuilt .a.)
duckdb-python:
	$(MAKE) -C $(DUCKDB_PYTHON_DIR)

# numpy cross-builds NumPy via meson-python against the wasm CPython
# (BLAS-less, single-threaded, wasm SIMD128; emscripten code-path masquerade).
# Independent of duckdb; needs the wasm CPython, so depends on cpython.
numpy: cpython
	$(call each-python,$(NUMPY_DIR))

# pandas cross-builds pandas via meson-python. Build inputs are the
# wasm CPython + a HOST numpy (installed by pandas' own toolchain, for C
# headers). numpy here is the RUNTIME companion (pandas can't run without
# it), so we also build the wasi numpy wheel to keep the data stack
# coherent — but it is not a compile-time input to pandas.
pandas: cpython numpy
	$(call each-python,$(PANDAS_DIR))

# ---- wheel collection ---------------------------------------------------
#
# Each subdir drops its wheel into <subdir>/out/. Copy whatever lands
# there into ./dist/. The .collected sentinel sequences `index` after
# the copy; the component deps above guarantee the wheels exist first.

wheels: $(DIST_DIR)/.collected

# Collect exactly the wheels this build made — each subdir's
# `print-wheel` (python.mk) names its wheel for a Python version — so a
# stale wheel lingering in a subdir's out/ (an older version of the
# package, or a Python left out of PYTHONS) never leaks into dist/.
$(DIST_DIR)/.collected: cffi cryptography pydantic-core regex pyyaml \
                        duckdb-python numpy pandas | $(DIST_DIR)
	rm -f $(DIST_DIR)/*.whl
	@set -e; for d in $(PER_VERSION_DIRS); do \
	  for v in $(PYTHONS); do \
	    w=$$($(MAKE) -s --no-print-directory -C $$d PYTHON=$$v print-wheel); \
	    echo "cp $$w"; cp "$$w" $(DIST_DIR)/; \
	  done; \
	done; \
	for d in $(ABI3_DIRS); do \
	  w=$$($(MAKE) -s --no-print-directory -C $$d print-wheel); \
	  echo "cp $$w"; cp "$$w" $(DIST_DIR)/; \
	done
	$(CHECK_PYTHON) -I $(THIS_DIR)scripts/check-wheel-abi.py \
	  --stable-abi $(STABLE_ABI_TOML) $(DIST_DIR)/*.whl
	cd $(DIST_DIR) && $(SHA256SUM) *.whl > SHA256SUMS
	@touch $@
	@echo "✓  wheels in $(DIST_DIR)/:"
	@ls -lh $(DIST_DIR)/*.whl | awk '{print "    "$$5"  "$$NF}'

$(DIST_DIR):
	mkdir -p $@

# ---- PEP 503 simple index -----------------------------------------------
#
# Layout produced:
#   dist/
#     <wheel files>
#     simple/
#       index.html                -- root listing (one <a> per package)
#       <pkg>/index.html          -- per-package listing with sha256
#
# pip is told to use file://.../dist/simple/ as its index URL; the
# per-package pages href="../../<filename>#sha256=…" resolves back to
# dist/<filename>.
#
# The package name is taken as the first dash-separated field of the
# wheel filename (PEP 427). cffi / cryptography are already in PEP 503
# normalized form, so no extra normalization is applied; if you ever
# add a wheel whose name uses '_' or mixed case, normalize first via
# `tr '[:upper:]' '[:lower:]' | sed 's/[-_.]\+/-/g'`.

index: $(DIST_DIR)/.collected
	@rm -rf $(INDEX_DIR)
	@mkdir -p $(INDEX_DIR)
	@pkgs=$$(ls $(DIST_DIR)/*.whl 2>/dev/null | xargs -n1 basename \
	         | awk -F- '{print $$1}' | sort -u); \
	 { echo '<!DOCTYPE html>'; \
	   echo '<html><head><meta name="pypi:repository-version" content="1.0"></head><body>'; \
	   for p in $$pkgs; do \
	     printf '  <a href="%s/">%s</a><br>\n' "$$p" "$$p"; \
	   done; \
	   echo '</body></html>'; \
	 } > $(INDEX_DIR)/index.html; \
	 for p in $$pkgs; do \
	   mkdir -p $(INDEX_DIR)/$$p; \
	   { echo '<!DOCTYPE html>'; \
	     echo '<html><head><meta name="pypi:repository-version" content="1.0"></head><body>'; \
	     for w in $(DIST_DIR)/$${p}-*.whl; do \
	       wn=$$(basename $$w); \
	       sha=$$($(SHA256SUM) $$w | awk '{print $$1}'); \
	       printf '  <a href="../../%s#sha256=%s">%s</a><br>\n' \
	              "$$wn" "$$sha" "$$wn"; \
	     done; \
	     echo '</body></html>'; \
	   } > $(INDEX_DIR)/$$p/index.html; \
	 done
	@echo "✓  PEP 503 index at $(INDEX_DIR)/"
	@echo "   pip install --index-url file://$(abspath $(INDEX_DIR))/ <pkg>"

# ---- docker: CI's environment on any machine ----------------------------
# The repo is mounted at /src; the build caches are named volumes, so
# rebuilds are incremental (unlike CI's). `docker volume rm` the three
# particle-wheels-* volumes to start clean. Builds are memory-hungry
# (LTO=full, duckdb): give Docker enough CPUs and memory.

DOCKER        ?= docker
DOCKER_IMAGE  ?= particle-python-wheels-build
TARGET        ?= wheels
ARGS          ?=
DOCKER_RUN     = $(DOCKER) run --rm $(1) \
                   -v $(THIS_DIR):/src -w /src \
                   -v particle-wheels-cache:/root/.cache \
                   -v particle-wheels-cargo-target:/root/cargo-target \
                   -v particle-wheels-cargo-registry:/usr/local/cargo/registry \
                   $(DOCKER_IMAGE)

.PHONY: docker-image docker-build docker-shell
docker-image:
	$(DOCKER) build -t $(DOCKER_IMAGE) $(THIS_DIR)docker

docker-build: docker-image
	$(call DOCKER_RUN,) make $(TARGET) $(ARGS)

docker-shell: docker-image
	$(call DOCKER_RUN,-it) bash

# ---- clean ---------------------------------------------------------------

clean:
	rm -rf $(DIST_DIR)
	-for d in $(CPYTHON_DIR) $(PER_VERSION_DIRS); do \
	  for v in $(PYTHON_VERSIONS); do $(MAKE) -C $$d PYTHON=$$v clean; done; \
	done
	-$(MAKE) -C $(LIBFFI_DIR) clean
	-for d in $(ABI3_DIRS); do $(MAKE) -C $$d clean; done
	-$(MAKE) -C $(DUCKDB_DIR) clean
