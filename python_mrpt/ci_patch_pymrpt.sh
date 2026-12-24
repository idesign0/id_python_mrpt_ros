#!/usr/bin/env bash
# ci_patch_pymrpt.sh <MRPT_SOURCE_DIR>
#
# Make MRPT's pre-generated pybind11 (binder) bindings compile under libc++ (macOS).
#
# Why: MRPT ships the binder-generated Python-binding .cpp files checked in under
# python/src/. They were generated on a libstdc++ toolchain, so a handful of the
# generated `cl.def(...)` lines spell out STL iterator types by their libstdc++
# IMPLEMENTATION names inside member-function-pointer casts:
#   - std::vector<T>::iterator  as  __gnu_cxx::__normal_iterator<T*, std::vector<T>>
#   - std::map<K,V>::iterator   as  std::_Rb_tree_iterator<std::pair<const K,V>>
#                                   (and _Rb_tree_const_iterator for the const form)
# libc++ has none of those names (its iterators are std::__wrap_iter / __map_iterator),
# so each such line fails to compile: "use of undeclared identifier '__gnu_cxx'" /
# "no member named '_Rb_tree_iterator' in namespace 'std'".
#
# Fix: DELETE those `cl.def(...)` lines. They bind std::vector/std::map begin()/end()/
# find()/insert()/erase() overloads that RETURN or TAKE a raw C++ iterator. Those
# iterator types are never registered as pybind11 types (no class_<...iterator...>
# anywhere), so calling any of these methods from Python throws "Unable to convert"
# on EVERY platform -- they are dead bindings. Dropping them changes no working Python
# API (containers keep __len__/__getitem__/__iter__/etc. from their other defs) and is
# independent of which element types appear, so it survives MRPT version bumps.
#
# Applied here (fork ExternalProject PATCH step) because the MRPT source is fetched at
# build time, not a submodule. Idempotent.
set -euo pipefail

SRC="${1:?usage: ci_patch_pymrpt.sh <mrpt-source-dir>}"
PAT='__gnu_cxx::__normal_iterator|_Rb_tree_iterator|_Rb_tree_const_iterator'

# Recurse without relying on bash globstar (macOS ships bash 3.2). NUL-safe file list.
total=0
while IFS= read -r -d '' f; do
  grep -qE "$PAT" "$f" || continue
  # Sanity: every reference must be on a `cl.def(` line (single-statement, single-line).
  bad=$(grep -nE "$PAT" "$f" | grep -vE 'cl\.def\(' || true)
  if [ -n "$bad" ]; then
    echo "ci_patch_pymrpt: WARNING: libstdc++ iterator ref NOT on a cl.def line in ${f#$SRC/}; leaving file untouched:" >&2
    echo "$bad" | head -3 >&2
    continue
  fi
  before=$(grep -cE "$PAT" "$f")
  perl -ni -e 'print unless (/cl\.def\(/ and /(__gnu_cxx::__normal_iterator|_Rb_tree_iterator|_Rb_tree_const_iterator)/)' "$f"
  echo "ci_patch_pymrpt: dropped $before dead iterator-typed cl.def line(s) in ${f#$SRC/}"
  total=$((total + before))
done < <(find "$SRC/python/src" -type f -name '*.cpp' -print0 2>/dev/null)

if [ "$total" -eq 0 ]; then
  echo "ci_patch_pymrpt: no libstdc++ iterator-typed cl.def lines found (already patched or layout changed)"
else
  echo "ci_patch_pymrpt: removed $total dead iterator-typed binding line(s) total"
fi

# --- nanogui bindings -------------------------------------------------------------------------
# The CMAKE_ARGS for this ExternalProject pass -DMRPT_BUILD_nanogui=OFF, so MRPT never configures
# its bundled nanogui and never produces nanogui/common.h. The checked-in binder bindings do not
# know that: python/src/pymrpt.sources still lists nanogui/common.cpp, nanogui/common_1.cpp and
# nanogui/glcanvas.cpp, which are compiled into pymrpt and fail with
#   fatal error: 'nanogui/common.h' file not found
# roughly 22 minutes into the build. The two settings simply disagree; with nanogui off, the three
# wrappers for it have nothing to wrap. mrpt/gui/MRPT2NanoguiGLCanvas.cpp goes with them: it is the
# fourth and last binding source that includes a nanogui header, and it is what the build actually
# stopped on once the three obvious ones were gone.
# Drop them from the source list rather than switch nanogui
# on, which would pull a whole OpenGL/GLFW GUI in for bindings nobody asked for. Idempotent.
SRCLIST="$SRC/python/src/pymrpt.sources"
if [ -f "$SRCLIST" ]; then
  n=$(grep -cE '^(nanogui/|mrpt/gui/MRPT2NanoguiGLCanvas\.cpp$)' "$SRCLIST" || true)
  if [ "${n:-0}" -gt 0 ]; then
    perl -ni -e 'print unless m{^nanogui/} or m{^mrpt/gui/MRPT2NanoguiGLCanvas\.cpp$}' "$SRCLIST"
    echo "ci_patch_pymrpt: dropped $n nanogui source(s) from pymrpt.sources (MRPT_BUILD_nanogui=OFF)"
  else
    echo "ci_patch_pymrpt: no nanogui sources listed (already patched or upstream changed)"
  fi
else
  echo "ci_patch_pymrpt: WARNING: $SRCLIST not found; nanogui sources not checked" >&2
fi

# --- bundled JPEG -----------------------------------------------------------------------------
# cmakemodules/script_jpeg.cmake reads
#   if(MSVC OR APPLE)
#     set(CMAKE_MRPT_HAS_JPEG_SYSTEM 0)   # i.e. use the bundled one
#   else()
#     find_package(JPEG)                  # only ever tried off Apple
# so on macOS MRPT never looks for a system libjpeg and always configures its bundled EP_JPEG --
# whose own first line is a pre-3.5 cmake_minimum_required that CMake 4 refuses, which is where the
# build stopped. That assumption is just stale: jpeg-turbo provides jpeglib.h on macOS like anywhere
# else. Dropping APPLE from the condition sends macOS down the find_package(JPEG) branch, and the
# bundled project is then never configured at all. Idempotent.
JPEGSCRIPT="$SRC/cmakemodules/script_jpeg.cmake"
if [ -f "$JPEGSCRIPT" ]; then
  if grep -q '^if(MSVC OR APPLE)' "$JPEGSCRIPT"; then
    perl -pi -e 's{^if\(MSVC OR APPLE\)$}{if(MSVC)  # ci: APPLE dropped, macOS has a system libjpeg}' "$JPEGSCRIPT"
    echo "ci_patch_pymrpt: script_jpeg.cmake now uses system JPEG on macOS (no bundled EP_JPEG)"
  else
    echo "ci_patch_pymrpt: script_jpeg.cmake already patched or upstream changed the condition"
  fi
else
  echo "ci_patch_pymrpt: WARNING: $JPEGSCRIPT not found" >&2
fi

# --- <cstddef> --------------------------------------------------------------------------------
# libc++ does not pull <cstddef> in behind the headers libstdc++ happens to, so a generated binding
# that names std::size_t without including it compiles on Linux and fails here with
#   error: no type named 'size_t' in namespace 'std'
# (python/src/mrpt/maps/CLogOddsGridMapLUT.cpp is the one in MRPT 2.15.3). Adding the include where
# it is used and missing is a smaller change than forcing -include cstddef onto every file, and it
# keeps working if upstream regenerates the bindings. Idempotent.
cst=0
while IFS= read -r -d '' f; do
  grep -q 'std::size_t' "$f" || continue
  grep -qE '#include[[:space:]]*<cstddef>' "$f" && continue
  perl -0777 -pi -e 's{\A}{#include <cstddef>  // ci: libc++ does not provide std::size_t transitively\n}' "$f"
  cst=$((cst + 1))
done < <(find "$SRC/python/src" -type f -name '*.cpp' -print0 2>/dev/null)
if [ "$cst" -gt 0 ]; then
  echo "ci_patch_pymrpt: added <cstddef> to $cst generated binding source(s)"
else
  echo "ci_patch_pymrpt: no generated source needed <cstddef>"
fi
