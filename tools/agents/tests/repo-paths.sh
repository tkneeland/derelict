#!/bin/bash
# Offline test for REPO_PATHS in hive-env.sh (#217): drive-letter (C:/ and C:\), POSIX (/x, /cygdrive/...) and relative
# entries. Relative entries resolve under HIVE_ROOT; absolute ones pass through unchanged. No network.
# macOS, Linux and Git Bash.   bash tools/agents/tests/repo-paths.sh
. "$(dirname "$0")/lib.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/hive-repopaths-test.XXXXXX") || exit 1; trap 'rm -rf "$T"' EXIT
hive_fixture "$T" || exit 1
unset REPO_PATH

# env_of <var> <REPO_PATHS value>: the value hive-env.sh leaves in <var>, read from a fresh shell that sources it
env_of() {
  REPO_PATHS=$2 HIVE_ACCOUNT=alice HIVE_STATE_DIR=$T/state bash -c ". '$AG/hive-env.sh' >/dev/null 2>&1 && printf '%s' \"\$$1\""
}

pass=0; fail=0
check() { # check <label> <got> <want>
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $1: got '$2', want '$3'"; fi
}

root=$(env_of HIVE_ROOT "$AG")
[ -n "$root" ] || { echo "FAIL could not read HIVE_ROOT from hive-env.sh"; exit 1; }

check "drive-letter forward slash" "$(env_of REPO_PATHS 'C:/x/y')" "C:/x/y"
check "drive-letter backslash"     "$(env_of REPO_PATHS 'C:\x\y')"  'C:\x\y'
check "drive-letter lowercase"     "$(env_of REPO_PATHS 'd:/x/y')"  "d:/x/y"
check "POSIX absolute"            "$(env_of REPO_PATHS '/x/y')"    "/x/y"
check "cygdrive absolute"         "$(env_of REPO_PATHS '/cygdrive/c/x/y')" "/cygdrive/c/x/y"
check "relative"                  "$(env_of REPO_PATHS 'x/y')"     "$root/x/y"
check "mixed list"                "$(env_of REPO_PATHS 'C:/a /x/y rel')" "C:/a /x/y $root/rel"

echo "repo-paths: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
