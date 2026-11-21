#!/usr/bin/env bash
# Drift check for docs/design.md (#502): every backticked repo path must exist, and every backticked
# `ClassName.member` whose class_name lives under scripts/ must name a real func/var/const/signal/enum there.
# Prints each offender with its design.md line number; exit 1 on any, 0 when clean.
# Only bash, grep, sed (portable to macOS BSD tools and Git Bash).
#   bash tests/test_design_refs.sh

cd "$(dirname "$0")/.." || exit 1
doc=docs/design.md
[ -f "$doc" ] || { echo "FAIL: $doc not found"; exit 1; }

# Deliberate mentions of things that no longer exist (design history), as "Class.member" entries.
#  - Raid.result_detail: the history note says the old Raid.result_detail was replaced; it is meant to be gone.
allow=" Raid.result_detail "

bad=0
fail() { echo "FAIL: $doc:$1: $2"; bad=1; }

# class name -> script file, one "Class path" line per class_name
classes=$(grep -rE '^class_name[[:space:]]+[A-Za-z_0-9]+' scripts --include='*.gd' |
  sed -E 's/^([^:]*):class_name[[:space:]]+([A-Za-z_0-9]+).*/\2 \1/')

# 1. Backticked repo paths.
grep -noE '`(scripts|scenes|tests|tools|docs|assets)/[^`]*`' "$doc" | while IFS= read -r hit; do
  line=${hit%%:*}; p=${hit#*:}; p=${p#\`}; p=${p%\`}
  case "$p" in *'*'*) continue ;; esac
  [ -e "$p" ] || fail "$line" "path \`$p\` does not exist"
done > "${TMPDIR:-/tmp}/design_refs.$$"

# 2. Backticked Class.member references.
grep -noE '`[A-Z][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*(\([^`]*\))?`' "$doc" | while IFS= read -r hit; do
  line=${hit%%:*}; r=${hit#*:}; r=${r#\`}; r=${r%\`}
  r=${r%%(*}
  cls=${r%%.*}; mem=${r#*.}
  case "$allow" in *" $cls.$mem "*) continue ;; esac
  file=$(printf '%s\n' "$classes" | sed -n "s|^$cls \(.*\)\$|\1|p" | head -1)
  [ -n "$file" ] || continue # not a script class (engine class, autoload, etc.)
  grep -qE "^[[:space:]]*((@export[A-Za-z_]*(\([^)]*\))?[[:space:]]+)?(static[[:space:]]+)?(func|var|const|signal|enum)[[:space:]]+$mem([^A-Za-z_0-9]|\$)|@export[A-Za-z_]*(\([^)]*\))?[[:space:]]+var[[:space:]]+$mem([^A-Za-z_0-9]|\$))" "$file" ||
    fail "$line" "\`$cls.$mem\` not declared in $file"
done >> "${TMPDIR:-/tmp}/design_refs.$$"

if [ -s "${TMPDIR:-/tmp}/design_refs.$$" ]; then
  cat "${TMPDIR:-/tmp}/design_refs.$$"; rm -f "${TMPDIR:-/tmp}/design_refs.$$"
  echo "FAIL: design.md has stale references"; exit 1
fi
rm -f "${TMPDIR:-/tmp}/design_refs.$$"
echo "PASS: design.md references are all current"
exit 0
