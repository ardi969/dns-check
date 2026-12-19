#!/usr/bin/env bash
# Smoke tests for dns-check. Offline: uses --input fixtures, no network.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
BIN="./dns-check"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf 'ok %d - %s\n' "$((PASS + FAIL))" "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf 'FAIL %d - %s\n' "$((PASS + FAIL))" "$1"; }
check() { # name condition...
    local name="$1"; shift
    if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}
contains() { grep -qF -- "$2" <<< "$1"; }

# Fixture: one agreeing domain (answer order differs), one where the
# system resolver is the odd one out, one NXDOMAIN everywhere.
cat > "$TMP/agree.txt" <<'EOF'
# comment lines and blanks are ignored

example.com|system|OK|93.184.215.14
example.com|1.1.1.1|OK|93.184.215.14
example.com|8.8.8.8|OK|93.184.215.14
multi.example|system|OK|10.0.0.2,10.0.0.1
multi.example|1.1.1.1|OK|10.0.0.1,10.0.0.2
multi.example|8.8.8.8|OK|10.0.0.1,10.0.0.2
EOF

out="$("$BIN" --input "$TMP/agree.txt" --no-color)"; rc=$?
check "agree: exit 0" test "$rc" -eq 0
check "agree: AGREE shown" contains "$out" "AGREE"
check "agree: no DISAGREE" bash -c "! grep -q DISAGREE <<< \"\$1\"" _ "$out"
check "agree: answer order ignored" contains "$out" "10.0.0.1, 10.0.0.2"
check "agree: resolver label shown" contains "$out" "1.1.1.1 (Cloudflare)"

cat > "$TMP/diff.txt" <<'EOF'
example.com|system|OK|192.0.2.99
example.com|1.1.1.1|OK|93.184.215.14
example.com|8.8.8.8|OK|93.184.215.14
EOF
out="$("$BIN" --input "$TMP/diff.txt" --no-color)"; rc=$?
check "diff: exit 1" test "$rc" -eq 1
check "diff: DISAGREE shown" contains "$out" "DISAGREE"
check "diff: exactly one DIFF flag (minority)" \
    test "$(grep -c 'DIFF' <<< "$out")" -eq 1
diff_line="$(grep 'DIFF' <<< "$out")"
check "diff: flagged row is the system resolver" contains "$diff_line" "system"

# Two resolvers disagreeing: no majority, both flagged.
cat > "$TMP/tie.txt" <<'EOF'
example.com|1.1.1.1|OK|93.184.215.14
example.com|8.8.8.8|OK|192.0.2.1
EOF
out="$("$BIN" --input "$TMP/tie.txt" --no-color)"; rc=$?
check "tie: exit 1" test "$rc" -eq 1
check "tie: both rows flagged" test "$(grep -c 'DIFF' <<< "$out")" -eq 2

# NXDOMAIN everywhere = agreement; NODATA vs OK = disagreement.
cat > "$TMP/nx.txt" <<'EOF'
nope.example|system|NXDOMAIN|
nope.example|1.1.1.1|NXDOMAIN|
nope.example|8.8.8.8|NXDOMAIN|
EOF
out="$("$BIN" --input "$TMP/nx.txt" --no-color)"; rc=$?
check "nxdomain: exit 0" test "$rc" -eq 0
check "nxdomain: status shown" contains "$out" "NXDOMAIN"

cat > "$TMP/nodata.txt" <<'EOF'
example.com|system|NODATA|
example.com|1.1.1.1|OK|93.184.215.14
example.com|8.8.8.8|OK|93.184.215.14
EOF
out="$("$BIN" --input "$TMP/nodata.txt" --no-color)"; rc=$?
check "nodata vs ok: exit 1" test "$rc" -eq 1

# Partial failure: one ERROR, rest agree -> exit 1, ERROR row not DIFF.
cat > "$TMP/partial.txt" <<'EOF'
example.com|system|ERROR|
example.com|1.1.1.1|OK|93.184.215.14
example.com|8.8.8.8|OK|93.184.215.14
EOF
out="$("$BIN" --input "$TMP/partial.txt" --no-color)"; rc=$?
check "partial: exit 1" test "$rc" -eq 1
check "partial: ERROR shown" contains "$out" "ERROR"
check "partial: no DIFF flag" bash -c "! grep -q DIFF <<< \"\$1\"" _ "$out"

# REFUSED/SERVFAIL are failures, not answers: they must not form a
# "majority" that flags the one real answer as DIFF.
cat > "$TMP/refused.txt" <<'EOF'
example.com|system|OK|93.184.215.14
example.com|1.1.1.1|REFUSED|
example.com|8.8.8.8|REFUSED|
EOF
out="$("$BIN" --input "$TMP/refused.txt" --no-color)"; rc=$?
check "refused: exit 1 (partial failure)" test "$rc" -eq 1
check "refused: real answer not flagged DIFF" \
    bash -c "! grep -q DIFF <<< \"\$1\"" _ "$out"
check "refused: status shown" contains "$out" "REFUSED"

# Every query failed -> exit 2.
cat > "$TMP/allfail.txt" <<'EOF'
example.com|system|ERROR|
example.com|1.1.1.1|ERROR|
EOF
"$BIN" --input "$TMP/allfail.txt" --no-color >/dev/null 2>&1; rc=$?
check "all failed: exit 2" test "$rc" -eq 2

# JSON: valid, agree flag, diff flag, answers array.
out="$("$BIN" --input "$TMP/diff.txt" --json)"; rc=$?
check "json: exit 1 on diff" test "$rc" -eq 1
check "json: valid + fields" python3 -c '
import json, sys
data = json.loads(sys.argv[1])
assert isinstance(data, list) and len(data) == 1
d = data[0]
assert d["domain"] == "example.com" and d["agree"] is False
assert len(d["results"]) == 3
diffs = [r for r in d["results"] if r["diff"]]
assert len(diffs) == 1 and diffs[0]["resolver"] == "system"
assert diffs[0]["answers"] == ["192.0.2.99"]
assert d["results"][1]["label"] == "Cloudflare"
' "$out"

out="$("$BIN" --input "$TMP/agree.txt" --json)"; rc=$?
check "json agree: exit 0" test "$rc" -eq 0
check "json agree: two domains, both agree" python3 -c '
import json, sys
data = json.loads(sys.argv[1])
assert len(data) == 2 and all(d["agree"] for d in data)
' "$out"

# Quiet: agreeing domains suppressed, summary on stderr.
out="$("$BIN" --input "$TMP/agree.txt" --quiet --no-color 2>"$TMP/err")"; rc=$?
check "quiet agree: exit 0" test "$rc" -eq 0
check "quiet agree: stdout empty" test -z "$out"
check "quiet agree: summary on stderr" contains "$(cat "$TMP/err")" "all resolvers agree"

cat "$TMP/agree.txt" "$TMP/diff.txt" > "$TMP/mixed.txt"
out="$("$BIN" --input "$TMP/mixed.txt" --quiet --no-color)"; rc=$?
check "quiet mixed: exit 1" test "$rc" -eq 1
check "quiet mixed: only disagreeing domain printed" \
    test "$(grep -c 'DISAGREE' <<< "$out")" -eq 1

# Domain filter with --input: only the named domain is reported.
out="$("$BIN" --input "$TMP/agree.txt" --no-color multi.example)"; rc=$?
check "filter: exit 0" test "$rc" -eq 0
check "filter: named domain shown" contains "$out" "multi.example"
check "filter: other domain hidden" \
    bash -c "! grep -q '^example.com' <<< \"\$1\"" _ "$out"

# Usage errors -> exit 2.
"$BIN" >/dev/null 2>&1; check "usage: no domain exit 2" test "$?" -eq 2
"$BIN" --bogus example.com >/dev/null 2>&1; check "usage: bad option exit 2" test "$?" -eq 2
"$BIN" -t 'A;B' example.com >/dev/null 2>&1; check "usage: bad type exit 2" test "$?" -eq 2
"$BIN" --timeout 0 example.com >/dev/null 2>&1; check "usage: timeout 0 exit 2" test "$?" -eq 2
"$BIN" --input "$TMP/missing.txt" >/dev/null 2>&1; check "usage: missing input exit 2" test "$?" -eq 2
printf 'garbage line\n' > "$TMP/bad.txt"
"$BIN" --input "$TMP/bad.txt" >/dev/null 2>&1; check "usage: bad input line exit 2" test "$?" -eq 2
"$BIN" 'bad..domain' >/dev/null 2>&1; check "usage: bad domain exit 2" test "$?" -eq 2

out="$("$BIN" --help)"; rc=$?
check "help: exit 0" test "$rc" -eq 0
check "help: mentions resolvers" contains "$out" "1.1.1.1"
out="$("$BIN" --version)"
check "version: printed" contains "$out" "dns-check 1.0.0"

# Color forced: escape codes present; NO_COLOR respected in auto mode.
out="$("$BIN" --input "$TMP/diff.txt" --color)"
# $1 is expanded by the inner bash -c, not here.
# shellcheck disable=SC2016
check "color: escapes present" bash -c 'grep -q "$(printf "\033")" <<< "$1"' _ "$out"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
