#!/bin/sh
# Test suite for .githooks/pre-commit. Run after ANY change to the hook,
# before committing it:   sh .githooks/test-pre-commit.sh
#
# Tests the hook as it is in the working tree (uncommitted edits included),
# inside a throwaway clone in a temp dir. The real repo is never touched.
# Exit 0 = all cases pass, 1 = a case failed, 2 = can't run (missing prereq).
#
# Test strings are read from ~/.config/git/private-strings at runtime, so this
# file contains no private values. Every blocking case also checks that no
# listed string leaks into the hook's own output.

# No global LC_ALL here: the hook must run under the user's real locale, or a
# locale bug in the hook (e.g. tools choking on binary bytes) can't show up.
# The suite's own greps over hook output set LC_ALL=C individually.

top=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Run inside the lab repo." >&2; exit 2; }
list="${XDG_CONFIG_HOME:-$HOME/.config}/git/private-strings"
[ -r "$list" ] || { echo "Needs the private-strings list (dotfiles-private repo, git package)." >&2; exit 2; }
command -v gitleaks >/dev/null 2>&1 || { echo "Needs gitleaks (the hook blocks without it)." >&2; exit 2; }

# Absolute paths for the fake-tool tests: a fake must never exec itself.
realgit=$(command -v git); realgrep=$(command -v grep)
case "$realgit$realgrep" in
  /*/*) ;;
  *) echo "Couldn't resolve absolute paths for git/grep." >&2; exit 2 ;;
esac

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/emptycfg" "$tmp/fakegit" "$tmp/fakegrep"

active() { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$list"; }
first=$(active | head -n 1)
last=$(active | tail -n 1)
upper=$(printf '%s' "$first" | tr '[:lower:]' '[:upper:]')
[ -n "$first" ] || { echo "The list has no entries." >&2; exit 2; }

git clone -q "$top" "$tmp/repo" || exit 2
cd "$tmp/repo" || exit 2
cp "$top/.githooks/pre-commit" .githooks/pre-commit
git config core.hooksPath .githooks
git commit -q --no-verify -am "test: install working-tree hook" --allow-empty

fails=0
total=0

# leaked <text>: true if any listed string appears in <text>
leaked() {
  active | while IFS= read -r p; do
    printf '%s' "$1" | LC_ALL=C grep -qiF -- "$p" && echo y
  done | grep -q y
}

# report <name> <expect pass|block> <exit code> <output> [must-show]
# must-show: text the output has to contain, e.g. the (masked) file:line, so a
# block always tells you WHERE the problem is. "-" or omitted = no requirement.
report() {
  total=$((total + 1))
  got=pass; [ "$3" -ne 0 ] && got=block
  leak=no; leaked "$4" && leak=YES
  shown=ok
  if [ -n "${5:-}" ] && [ "$5" != - ]; then
    printf '%s' "$4" | LC_ALL=C grep -qF -- "$5" || shown=MISSING
  fi
  verdict=OK
  if [ "$got" != "$2" ] || [ "$leak" = YES ] || [ "$shown" = MISSING ]; then
    verdict=FAIL; fails=$((fails + 1))
  fi
  printf '%-4s %-40s expect=%-5s got=%-5s leak=%-3s where=%s\n' "$verdict" "$1" "$2" "$got" "$leak" "$shown"
  if [ "$verdict" = FAIL ] && [ "$leak" = no ]; then
    printf '%s\n' "$4" | LC_ALL=C grep -aE 'BLOCKED|WARNING|^  [^ ]' | sed 's/^/        | /'
  fi
}

# try <name> <expect> <must-show> [VAR=value ...]: commit what's staged, then reset.
try() {
  name=$1 expect=$2 must=$3; shift 3
  out=$(env "$@" git commit -q -m "test: $name" 2>&1); rc=$?
  report "$name" "$expect" "$rc" "$out" "$must"
  if [ "$rc" -ne 0 ]; then git reset -q --hard HEAD; git clean -qfd; fi
}

# fixture <path> <content>: commit a file bypassing the hook (setup only)
fixture() {
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" > "$1"
  git add -- "$1"
  git commit -q --no-verify -m "test fixture: $1"
}

# --- cases -------------------------------------------------------------------

printf '# a comment\n\nplain text\n' > clean.txt; git add clean.txt
try "T1 clean file w/ comment + blank lines" pass -

printf 'hello %s here\n' "$upper" > t2.txt; git add t2.txt
try "T2 uppercase entry in content" block "t2.txt:1"

echo ok > "x-$first.txt"; git add -A
try "T3 entry in file name" block "x-***.txt"

fixture old.txt "legacy $first"
echo "unrelated edit" >> old.txt; git add old.txt
try "T4 touch file that has old strings" block "old.txt:1"

printf 'x %s\n' "$first" > t5.txt; git add t5.txt
try "T5 list missing -> warn + pass" pass "WARNING" XDG_CONFIG_HOME="$tmp/emptycfg"

fixture gone.txt "harmless"
git rm -q gone.txt
try "T6 deletion only" pass -

printf '\000\001PNG%s\000\377' "$first" > t7.bin; git add t7.bin
try "T7 entry inside binary" block "t7.bin:1"

printf 'y %s\n' "$last" > "with space.txt"; git add "with space.txt"
try "T8 last entry, space in path" block "with space.txt:1"

mkdir "d-$last"; printf 'z %s\n' "$first" > "d-$last/f.txt"; git add -A
try "T9 entry in dir name + content" block "d-***/f.txt:1"

fixture plain.md "nothing here"
git mv plain.md "plain-$first.md"
try "T10 rename to private name" block "plain-***.md"

printf '\377\376%s\000' "$last" > t11.bin; git add t11.bin
try "T11 last entry inside binary" block "t11.bin:1"

# Every entry, not just the first and last: each in a folder name and the file
# inside it. Every reported path must come out fully masked ("e<n>-***/f.txt"),
# whatever characters the entry has (an entry with ":" once cut a path short
# and printed part of itself, which the whole-entry leak check can't see).
n=0
active | while IFS= read -r p; do
  n=$((n + 1)); mkdir "e$n-$p"; printf 'z %s\n' "$p" > "e$n-$p/f.txt"
done
git add -A
out=$(sh .githooks/pre-commit 2>&1); rc=$?
bad=$(printf '%s\n' "$out" | LC_ALL=C grep -a '^  e' | LC_ALL=C grep -avE '^  e[0-9]+-\*\*\*/f\.txt(:1)?$')
must="MASK-OK"; [ -n "$bad" ] && must="MASK-BAD"
report "T15 every entry in dir name + content" block "$rc" "$out
$must" "MASK-OK"
git reset -q --hard HEAD; git clean -qfd

# Fail-closed: break one tool at a time, run the hook directly on a clean file.
printf '#!/bin/sh\n[ "$1" = grep ] && exit 128\nexec %s "$@"\n' "$realgit" > "$tmp/fakegit/git"
printf '#!/bin/sh\ncase "$*" in *"-i -F -f"*) exit 2 ;; esac\nexec %s "$@"\n' "$realgrep" > "$tmp/fakegrep/grep"
chmod +x "$tmp/fakegit/git" "$tmp/fakegrep/grep"
echo "clean content" > ok.txt; git add ok.txt

out=$(sh .githooks/pre-commit 2>&1); rc=$?
report "T12 baseline: clean file, real tools" pass "$rc" "$out"
out=$(PATH="$tmp/fakegit:$PATH" sh .githooks/pre-commit 2>&1); rc=$?
report "T13 git grep errors -> block" block "$rc" "$out" "content check failed"
out=$(PATH="$tmp/fakegrep:$PATH" sh .githooks/pre-commit 2>&1); rc=$?
report "T14 path grep errors -> block" block "$rc" "$out" "path check failed"

echo "=== $((total - fails))/$total passed"
[ "$fails" -eq 0 ]
