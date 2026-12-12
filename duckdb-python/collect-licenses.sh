#!/bin/sh
# collect-licenses.sh DEST — copy the license files of everything compiled
# into the duckdb wheel's _duckdb module into DEST (the wheel's
# *.dist-info/licenses/), one directory per component. The Makefile then
# lists every file as a License-File in METADATA.
#
# Sources come from the environment (set by the Makefile): DPY_SRC,
# CORE_SRC, INET_SRC, EXCEL_SRC, HTTPFS_SRC, EXPAT_SRC, MINIZIP_SRC,
# NANOBIND_PKG (the installed nanobind package dir) and REPO_LICENSE.
#
# Not included, and why:
#   - core third_party/catch, imdb: test and benchmark code, not built;
#     jemalloc: not built on wasm.
#   - wasi-libc's emulated mman object and compiler-rt: Apache-2.0 WITH
#     LLVM-exception, which waives attribution for compiled code.
#   - libc++/libc++abi/libunwind: provided by the particle runtime, not
#     bundled here.
#   - nanoarrow (core src/common/adbc/nanoarrow): Apache-2.0 source files
#     with no license file of their own; the Apache-2.0 text ships with
#     third_party/parquet.
set -eu

dest=$1
rm -rf "$dest"
mkdir -p "$dest"

# copy SRC_DIR NAME: SRC_DIR's top-level license files into DEST/NAME.
copy() {
  found=
  for f in "$1"/LICENSE* "$1"/LICENCE* "$1"/COPYING* "$1"/NOTICE*; do
    [ -f "$f" ] || continue
    mkdir -p "$dest/$2"
    cp "$f" "$dest/$2/"
    found=1
  done
  [ -n "$found" ] || { echo "collect-licenses: no license file in $1" >&2; exit 1; }
}

cp "$DPY_SRC/LICENSE" "$dest/LICENSE"
copy "$CORE_SRC" duckdb
for d in "$CORE_SRC"/third_party/*/; do
  name=$(basename "$d")
  case $name in
    catch|imdb|jemalloc) continue ;;
    # thrift's sources carry Apache-2.0 headers but no license file; the
    # Apache-2.0 text is in third_party/parquet.
    thrift) continue ;;
  esac
  copy "$d" "duckdb/third_party/$name"
done
copy "$INET_SRC" extensions/inet
copy "$EXCEL_SRC" extensions/excel
copy "$HTTPFS_SRC" extensions/httpfs
copy "$EXPAT_SRC" expat
copy "$MINIZIP_SRC" minizip-ng

# nanobind: its license is in the installed dist-info, not the package.
mkdir -p "$dest/nanobind"
cp "$NANOBIND_PKG"/../nanobind-*.dist-info/licenses/LICENSE "$dest/nanobind/LICENSE"
# nanobind's bundled tsl::robin_map has its MIT license only as the
# header comment of robin_map.h.
mkdir -p "$dest/nanobind/robin_map"
sed -n '2,/^ \*\//p' "$NANOBIND_PKG/ext/robin_map/include/tsl/robin_map.h" \
  | sed -e '$d' -e 's/^ \* \{0,1\}//' > "$dest/nanobind/robin_map/LICENSE"
grep -q 'MIT License' "$dest/nanobind/robin_map/LICENSE" \
  || { echo "collect-licenses: robin_map license header not found" >&2; exit 1; }

# This repo's wasi:http client for httpfs (duckdb-httpfs-wasi/).
mkdir -p "$dest/wasi-http-client"
cp "$REPO_LICENSE" "$dest/wasi-http-client/LICENSE"
