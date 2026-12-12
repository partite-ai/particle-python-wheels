# Python wheels for WASI

Cross-builds of selected Python packages for the **`wasm32-wasip2`**
target, plus a PEP 503 simple index that `pip` can consume alongside
PyPI.

The wheels are intended for embedding in WASI-hosted CPython
environments with dynamic linking — the particle Python runtime: stock
CPython 3.15, and for 3.14 [dicej's fork][cpython-fork], which adds the
dynamic linking 3.14 lacks. Each wheel's platform tag is `wasi_wasm32`,
so pip ignores them on non-WASI hosts.

## Consume

From a wasi-targeted pip (i.e. running inside a `wasm32-wasip2` CPython):

```
pip install \
  --extra-index-url https://<owner>.github.io/<repo>/simple/ \
  cffi cryptography pydantic-core regex pyyaml duckdb numpy pandas
```

`--extra-index-url` keeps PyPI as the primary source. Our index only
gets picked when pip is resolving a wasi-compatible wheel of a package
we ship.

## Packaged versions

| Package       | Version    | Wheel tags                                      |
| ------------- | ---------- | ----------------------------------------------- |
| cffi          | 2.1.1      | `cp314-cp314-wasi_wasm32`, `cp315-cp315-...`    |
| cryptography  | 51.0.1     | `cp314-abi3-wasi_wasm32` (one wheel, 3.14+)     |
| pydantic-core | 2.50.5     | `cp314-cp314-wasi_wasm32`, `cp315-cp315-...`    |
| regex         | 2026.12.10 | `cp314-cp314-wasi_wasm32`, `cp315-cp315-...`    |
| PyYAML        | 6.0.4      | `cp314-cp314-wasi_wasm32`, `cp315-cp315-...`    |
| duckdb        | 2.0.1      | `cp314-abi3-wasi_wasm32` (one wheel, 3.14+)     |
| numpy         | 2.5.5      | `cp314-cp314-wasi_wasm32`, `cp315-cp315-...`    |
| pandas        | 3.1.2      | `cp314-cp314-wasi_wasm32`, `cp315-cp315-...`    |

Versions are pinned in each subdir's Makefile (`CFFI_VERSION`,
`CRYPTOGRAPHY_VERSION`, `PYDANTIC_CORE_VERSION`, `REGEX_VERSION`,
`PYYAML_VERSION`, `DUCKDB_PYTHON_VERSION`, `NUMPY_VERSION`,
`PANDAS_VERSION`). Bump there, push a new `v*` tag, and the release
workflow rebuilds. pydantic-core's version is the one the current
pydantic pins exactly (`pydantic-core==X`).

### Python versions

[`python.mk`](./python.mk) lists the Python versions (`PYTHON_VERSIONS`)
and where each one's CPython comes from. A C extension only loads on the
Python minor version it was compiled for, unless it limits itself to
CPython's stable ABI (abi3), so every wheel is built once per version and
tagged `cpXY-cpXY` — except cryptography (which enables PyO3's abi3
feature) and duckdb (whose nanobind binding builds against the stable
ABI, as upstream ships it): they're built once, against the oldest
version, and tagged `cp314-abi3`.

`scripts/check-wheel-abi.py` checks every wheel the build collects: a
`cpXY-cpXY` wheel's modules must be named `.cpython-XY-...`, an abi3
wheel's may import nothing from CPython outside the stable ABI, and no
module may need a shared library the runtime doesn't provide. Every
wheel must also carry its license files (see [License](#license)).

### C++

The particle Python runtime provides the C++ runtime: wasi-sdk's
exceptions build of `libc++.so`, `libc++abi.so` and `libunwind.so`. C++
code here is compiled with wasm exception handling (`-fwasm-exceptions
-mllvm -wasm-use-legacy-eh=false`) and links against those libraries
(`-l:libc++.so -l:libc++abi.so -l:libunwind.so` from the sysroot's
`lib/wasm32-wasip2/eh/`), so modules share one C++ runtime and one
exception tag: an exception thrown in one module can be caught in
another. Wheels must be built with the runtime's wasi-sdk version (35).

Adding a version: add its `PYTHON_<minor>_*` block to `python.mk` and
append it to `PYTHON_VERSIONS`. Every wheel then builds for it.

duckdb, numpy and pandas form a data stack: duckdb bundles 6 extensions
(core_functions/parquet/json/inet/excel + remote reads over `wasi:http`
via httpfs); numpy is BLAS-less with wasm SIMD128; pandas builds on
numpy. duckdb compiles against numpy's C headers (from the wasm numpy
wheel), but its numpy/pandas/pyarrow integrations are runtime-optional
(the methods raise `ImportError` if the module is absent).

## Build locally

Prerequisites (the [`.devcontainer/`](./.devcontainer) ships all of
these):

- WASI SDK 35 at `/opt/wasi-sdk` (or set `WASI_SDK_PATH`)
- Rust stable with the `wasm32-wasip2` target
- `cargo`, `uv` (Astral), `curl`, `tar`, a C compiler on `PATH`

No Python is needed: the CPython build also makes a native interpreter
of each version, and the build tools' venvs run on it.

```
make                    # build wheels, collect into ./dist/, emit ./dist/simple/
make wheels             # just wheels into ./dist/ (skip the index)
make PYTHONS=3.15       # only some Python versions
make cffi               # one component, every version (recurses into the subdir)
make -C cffi PYTHON=3.14  # one component, one version
make clean              # wipe ./dist/ and each subdir's outputs
```

The cpython, regex, PyYAML, cffi, pydantic-core, numpy and pandas builds
also run on macOS; cryptography and duckdb download Linux tools, so they
build on Linux.

### In Docker (any machine)

`make docker-build` runs the build in a Linux container with CI's
toolchain ([`docker/Dockerfile`](./docker/Dockerfile)): the repo is
mounted, and the build caches are Docker volumes, so rebuilds are
incremental.

```
make docker-build                                    # make wheels
make docker-build TARGET=duckdb-python ARGS='PYTHONS=3.15'
make docker-shell                                    # a shell in it
```

To start clean, `docker volume rm particle-wheels-cache
particle-wheels-cargo-target particle-wheels-cargo-registry`. Give
Docker enough CPUs and memory: LTO and duckdb are heavy.

First run is slow — CPython cross-builds + AWS-LC compile dominate.
Incremental rebuilds are near-instant; child Makefiles handle their
own up-to-date checks. Heavy build trees live under `$HOME/.cache/`
and `$HOME/cargo-target/` (not the workspace) so they survive
`make clean` and don't fight with virtiofs.

### Debug builds (`DEBUG=1`)

Build a single wheel with DWARF debug symbols for source-level
debugging in a DWARF-aware wasm engine (function names, line tables):

```
make duckdb-python DEBUG=1   # any one component; DEBUG propagates to the subdir
```

`DEBUG=1` adds `-g` without lowering optimization (`-O2`/`--release`
stays) and never strips. Toggling `DEBUG` forces the relevant objects to
recompile (the C/CMake builds key off a build-mode stamp; cargo and meson
re-trigger on their flag/cross-file change). The debug wheel keeps its
normal filename, so it **overwrites** the release wheel in the subdir's
`out/` — rebuild without `DEBUG` before a top-level `make`/`make wheels`
collects into `dist/`, or that debug wheel will be the one published.

## Publishing

Push a `v*` tag. [`.github/workflows/release.yml`](./.github/workflows/release.yml)
then:

1. Cross-builds the wheels (same path as local `make`).
2. Creates a GitHub Release for the tag with the wheels and a
   `SHA256SUMS` manifest as assets.
3. Regenerates the PEP 503 index against the **latest** release and
   deploys it to GitHub Pages at
   `https://partite-ai.github.io/particle-python-wheels/simple/`.

```
git tag v0.1.0
git push --tags
```

**One-time repo setup:** Settings → Pages → Source: *GitHub Actions*.
The default `GITHUB_TOKEN` covers everything else (Releases + Pages
deploy).

To publish a build without advancing the index, tag with a pre-release
suffix (e.g. `v0.2.0rc1`) and mark the resulting Release as a
pre-release. `scripts/build-pages-index.sh` resolves "latest" via
GitHub's non-prerelease-non-draft pointer and will skip it.

`.github/workflows/build.yml` runs on every push to `main` and every PR
as a CI gate — same toolchain, same build steps, but uploads `dist/`
as a workflow artifact instead of publishing.

## Repo layout

```
python.mk        The Python versions, and the per-version paths and
                 wheel tags every subdir Makefile uses.

cpython/         CPython cross-build, one per Python version (libpython
                 + headers + a native interpreter for the build tools).
                 Supporting input for every wheel; not a wheel.
                 Builds into $HOME/cargo-target/ — this directory only
                 holds the Makefile.

libffi-wasi/     libffi's headers for wasm32-wasip2, for building
                 cffi; not a wheel. libffi itself is the engine's
                 libffi.so.

cffi/            cffi wheel. Compiled against the wasm CPython
                 above, using the engine's libffi; assembled by hand
                 (zip-wheel.go) so we don't drag in host setuptools.

cryptography/    pyca/cryptography wheel. Pulls in AWS-LC as its
                 OpenSSL replacement; driven by maturin. abi3: built
                 once.

pydantic-core/   pydantic-core wheel. Pure-Rust + PyO3; the
                 lightest of the wheel builds (no C deps, no host
                 codegen step).

regex/           regex wheel (mrab-regex). Hand-compiled C
                 extension against the wasm CPython, assembled
                 directly (no setuptools); pattern closest to cffi.

pyyaml/          PyYAML wheel. Also cross-builds libyaml 0.2.5
                 (autotools) and runs Cython on _yaml.pyx → _yaml.c
                 inline — PyYAML's sdist dropped the
                 pre-generated .c. Heaviest of the hand-built wheels.

duckdb/          DuckDB v2.0.1 cross-build as libduckdb_static.a +
                 headers for wasm32-wasip2 (CMake + wasi-sdk;
                 -fwasm-exceptions, single-threaded, no builtin
                 extensions, no httplib). Phase 1: supporting static
                 lib + the core porting patches; not a wheel.

duckdb-python/   DuckDB Python wheel (abi3, built once).
                 Phase 2: rebuilds core and cross-compiles the upstream
                 nanobind binding against the wasm CPython's stable
                 ABI, with numpy's C headers from the wasm numpy
                 wheel; numpy/pandas/pyarrow stay runtime-optional
                 (.df()/.arrow()/.fetchnumpy() raise ImportError if
                 absent). Reuses duckdb/'s core tarball + patches;
                 patches-dpy/ adapts the binding's CMake to wasi.
                 Statically links 6 extensions (no runtime download):
                 core_functions, parquet, json (in-tree); inet
                 (out-of-tree, 0 deps); excel (out-of-tree, needs
                 cross-built expat + minizip-ng + cpython's zlib);
                 httpfs (out-of-tree, patches-httpfs/: curl and
                 OpenSSL replaced by the wasi:http client in
                 duckdb-httpfs-wasi/). icu is left out for size.

numpy/           NumPy wheel.
                 meson-python cross-build against the wasm CPython:
                 BLAS-less (reference fallbacks), single-threaded;
                 masquerades as emscripten (-D__EMSCRIPTEN__=1 +
                 cross-file system=emscripten) to reuse numpy's only
                 wasm-capable code paths. -msimd128 lets LLVM
                 auto-vectorize the scalar loops (numpy's own
                 universal-intrinsics have no wasm backend). A clang
                 wrapper strips GNU-ld --start-group (wasm-ld rejects
                 it). One patch disables the dladdr-based temp elision.
                 C++ is built with wasm exceptions, against the
                 runtime's shared C++ runtime (see "C++").

pandas/          pandas wheel.
                 meson-python cross-build reusing the numpy/ machinery
                 (same cross-file, clang wrapper, import-dynamic link,
                 shared C++ runtime, -msimd128). Compiles against a
                 HOST numpy's C headers (numpy is pandas' build-time
                 C-API dep and runtime companion — shipped as the
                 separate numpy/ wheel). numpy 2.x's npy_cpu.h already
                 knows __wasm__, so no numpy-header patching is needed.

scripts/         build-pages-index.sh — emits the PEP 503 simple/ tree
                 at release time, pointing at the latest Release's
                 wheels. check-wheel-abi.py — checks each wheel's
                 modules against its tag (see "Python versions").

.github/         build.yml (CI gate), release.yml (publish on v* tag),
                 actions/setup-wasi-toolchain/ (shared composite).

.devcontainer/   Docker setup for local dev. Mirrors the toolchain the
                 CI composite installs, so a green CI run implies the
                 container also builds clean.

Makefile         Drives the sub-builds for each Python version,
                 collects and checks wheels into ./dist/, emits
                 ./dist/simple/.
```

## Notes

**Why this and not just PyPI?** PyPI ships no `wasm32-wasip2` wheels
for `cffi` or `cryptography`. Cross-compiling them is nontrivial —
cryptography wants OpenSSL or a replacement (we use AWS-LC); cffi wants
libffi (particle's Python engine provides it, as `libffi.so`; it calls
C functions of common signatures and has no callbacks). This repo
collects those builds in one place behind a normal pip index.

**Why dicej's CPython fork for 3.14?** CPython 3.14 can't dynamically
load extension modules on wasi. The patches at [`0e13686`][cpython-rev]
add a dynamic-linking path, and the 3.14 wheels are built against that
exact revision (`PYTHON_3.14_REV` in [`python.mk`](./python.mk)). From
3.15 it's upstream (`--enable-wasm-dynamic-linking`), so 3.15 builds
from stock CPython.

**Why platform tag `wasi_wasm32`?** It marks the wheels as
WASI-specific so pip on non-WASI hosts treats them as incompatible
and falls through to PyPI. Without this tag the wheels would be
picked on regular linux/mac/win interpreters too — and fail to load,
because the `.so`s inside are wasm.

## License

This repository's own code — the Makefiles, scripts, patches and the
wasi:http client in `duckdb-httpfs-wasi/` — is licensed under the
[Apache License 2.0](./LICENSE). The wheels it builds are not: each
stays under its upstream project's license, plus the licenses of any
libraries built into it. Each wheel carries those license files in
`*.dist-info/licenses/`, listed as `License-File` in its METADATA: the
hand-built wheels (cffi, regex, PyYAML, duckdb) copy them in, and
cryptography adds AWS-LC's to what maturin packages.

[cpython-fork]: https://github.com/dicej/cpython
[cpython-rev]: https://github.com/dicej/cpython/commit/0e13686da8bb881b059d35e23c32bcd2e6440099
