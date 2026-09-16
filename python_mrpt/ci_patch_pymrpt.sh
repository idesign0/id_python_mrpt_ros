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
