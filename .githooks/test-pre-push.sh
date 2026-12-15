#!/bin/sh
# Test suite for .githooks/pre-push. Run after ANY change to the hook,
# before committing it:   sh .githooks/test-pre-push.sh
#
# Tests the hook as it is in the working tree, inside a throwaway clone whose
# `origin` is removed (nothing can be pushed back to the real repo). Two local
# bare repos stand in for the remotes: `gh` (GitHub) and `fj` (Forgejo). There
# is no trusted remote: both must get the same public rules. `fj` keeps an old
# URL-style trust setting on purpose, to prove the hook ignores it. Every case
# that should block also verifies that the remote did not change.
# Exit 0 = all cases pass, 1 = a case failed, 2 = can't run (missing prereq).
#
# Test strings are read from ~/.config/git/private-strings at runtime, so this
# file contains no private values. Every case also checks that no listed string
# leaks into the hook's output.

# No global LC_ALL: the hook must run under the user's real locale.

top=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Run inside the lab repo." >&2; exit 2; }
list="${XDG_CONFIG_HOME:-$HOME/.config}/git/private-strings"
[ -r "$list" ] || { echo "Needs the private-strings list (dotfiles-private repo, git package)." >&2; exit 2; }
command -v gitleaks >/dev/null 2>&1 || { echo "Needs gitleaks." >&2; exit 2; }

realgit=$(command -v git); realgrep=$(command -v grep)
case "$realgit$realgrep" in
  /*/*) ;;
  *) echo "Couldn't resolve absolute paths for git/grep." >&2; exit 2 ;;
esac

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/emptycfg" "$tmp/hooks" "$tmp/fakegit" "$tmp/fakegrep"

active() { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$list"; }
first=$(active | head -n 1)
last=$(active | tail -n 1)
[ -n "$first" ] || { echo "The list has no entries." >&2; exit 2; }

git clone -q "$top" "$tmp/repo" || exit 2
cd "$tmp/repo" || exit 2
git remote remove origin
# Hooks from outside the work tree, so they can't change with what's checked out.
cp "$top/.githooks/pre-push" "$tmp/hooks/pre-push"
chmod +x "$tmp/hooks/pre-push"
git config core.hooksPath "$tmp/hooks"
git init -q --bare "$tmp/gh.git"
# Let P20 test the hook's handling of deletes, not the bare repo's own refusal.
git -C "$tmp/gh.git" config receive.denyDeleteCurrent ignore
git init -q --bare "$tmp/fj.git"
git remote add gh "$tmp/gh.git"
git remote add fj "$tmp/fj.git"
# Leftover from the old trust design (removed 2026-12-02): must be ignored.
git config remote.fj.trusted "$tmp/fj.git"

fails=0
total=0
ZERO=0000000000000000000000000000000000000000

# Build a commit without touching the work tree.
# pub_commit <parent|-> <message> <path> <content|__DELETE__> [...]  -> prints sha
# Optional: AUTHOR_EMAIL=... set beforehand to override the author email.
pub_commit() {
  parent=$1 msg=$2; shift 2
  idx="$tmp/index"; rm -f "$idx"
  if [ "$parent" != - ]; then GIT_INDEX_FILE=$idx git read-tree "$parent" || return 1; fi
  while [ $# -ge 2 ]; do
    if [ "$2" = __DELETE__ ]; then
      GIT_INDEX_FILE=$idx git update-index --force-remove -- "$1"
    else
      b=$(printf '%s\n' "$2" | git hash-object -w --stdin)
      GIT_INDEX_FILE=$idx git update-index --add --cacheinfo "100644,$b,$1"
    fi
    shift 2
  done
  t=$(GIT_INDEX_FILE=$idx git write-tree) || return 1
  rm -f "$idx"
  set -- "$t"
  [ "$parent" != - ] && set -- "$t" -p "$parent"
  if [ -n "${AUTHOR_EMAIL:-}" ]; then
    printf '%s\n' "$msg" | env GIT_AUTHOR_EMAIL="$AUTHOR_EMAIL" git commit-tree "$@"
  else
    printf '%s\n' "$msg" | git commit-tree "$@"
  fi
}

setpub() { git update-ref refs/heads/public "$1"; }

leaked() {
  active | while IFS= read -r p; do
    printf '%s' "$1" | LC_ALL=C grep -qiF -- "$p" && echo y
  done | grep -q y
}

# State of every fake remote, so a block can be verified to have sent nothing.
remotes_state() { for r in "$tmp"/*.git; do echo "$r"; git ls-remote "$r" 2>/dev/null; done; }

# report <name> <expect pass|block> <exit> <output> <must-show|-> <remote changed yes|no>
report() {
  total=$((total + 1))
  got=pass; [ "$3" -ne 0 ] && got=block
  leak=no; leaked "$4" && leak=YES
  shown=ok
  if [ "$5" != - ]; then printf '%s' "$4" | LC_ALL=C grep -qF -- "$5" || shown=MISSING; fi
  pushed=$6
  bad=no
  [ "$got" != "$2" ] && bad=yes
  [ "$leak" = YES ] && bad=yes
  [ "$shown" = MISSING ] && bad=yes
  [ "$2" = block ] && [ "$pushed" = yes ] && bad=yes
  verdict=OK; [ "$bad" = yes ] && { verdict=FAIL; fails=$((fails + 1)); }
  printf '%-4s %-42s expect=%-5s got=%-5s leak=%-3s where=%-7s changed=%s\n' \
    "$verdict" "$1" "$2" "$got" "$leak" "$shown" "$pushed"
  if [ "$verdict" = FAIL ] && [ "$leak" = no ]; then
    printf '%s\n' "$4" | sed 's/^/        | /'
  fi
}

# try_push <name> <expect> <must-show|-> <remote> <refspec...>
# Set ENVX="VAR=value" beforehand for one extra environment variable.
try_push() {
  name=$1 expect=$2 must=$3 r=$4; shift 4
  before=$(remotes_state)
  # --force: worst case. Force (or a brand-new remote branch) skips git's own
  # non-fast-forward rejection, so the hook must hold on its own.
  if [ -n "${ENVX:-}" ]; then out=$(env "$ENVX" git push -q --force "$r" "$@" 2>&1); rc=$?
  else out=$(git push -q --force "$r" "$@" 2>&1); rc=$?; fi
  after=$(remotes_state)
  changed=no; [ "$before" != "$after" ] && changed=yes
  report "$name" "$expect" "$rc" "$out" "$must" "$changed"
}

# --- fixtures ----------------------------------------------------------------

# The clone's real history plays the "archived" history: it must never go public.
git branch -q archive HEAD
# A fresh root plays the fresh-start commit, pinned next to the hook.
base=$(pub_commit - "Fresh start" README.md "hello" "dir/a.txt" "content") || exit 2
echo "$base" > "$tmp/hooks/public-root"
setmain() { git update-ref refs/heads/main "$1"; }

# --- cases -------------------------------------------------------------------

setmain "$base"
try_push "P1 clean main, first push (full scan)" pass "scanning 1 commit" gh main
setmain "$(pub_commit "$base" "next" n.txt "n")"
try_push "P2 clean main, next push (new only)" pass "scanning 1 commit" gh main
tip=$(git rev-parse main)

git update-ref refs/heads/feature "$(pub_commit "$tip" "work" w.txt "w")"
try_push "P3 work branch, same name (new only)" pass "scanning 1 commit" gh feature
try_push "P4 main to another remote branch" block "must keep its name" gh main:other
try_push "P4b work branch onto remote main" block "must keep its name" gh feature:main
try_push "P5 clean main to Forgejo, still scanned" pass "scanning" fj main

setmain "$(git rev-parse archive)"
try_push "P6 archived history as main" block "pinned public root" gh main
other=$(pub_commit - "unrelated" u.txt "u")
setmain "$(printf 'merge\n' | git commit-tree "$(git rev-parse "$tip^{tree}")" -p "$tip" -p "$other")"
try_push "P7 unrelated history merged in" block "pinned public root" gh main

setmain "$(pub_commit "$tip" "add file" leak.txt "x $first")"
try_push "P8 private string in content" block "leak.txt:1" gh main
c1=$(pub_commit "$tip" "add old" old.txt "legacy $last")
setmain "$(pub_commit "$c1" "remove old" old.txt __DELETE__)"
try_push "P9 string only in an earlier new commit" block "old.txt:1" gh main
setmain "$(pub_commit "$tip" "mention $first in message" m.txt "m")"
try_push "P10 private string in commit message" block "author/committer/message" gh main
AUTHOR_EMAIL="someone@$first.example"
setmain "$(pub_commit "$tip" "authored" a2.txt "a")"
AUTHOR_EMAIL=
try_push "P11 private string in author email" block "author/committer/message" gh main
setmain "$(pub_commit "$tip" "add notes" "notes-$first.txt" "n")"
try_push "P12 private string in file path" block "notes-***.txt" gh main
# A random GitHub-token-shaped string, built at runtime so this file has none.
tok="gh""p_$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 36)"
setmain "$(pub_commit "$tip" "add config" config.txt "token = $tok")"
try_push "P13 secret (gitleaks) in content" block "gitleaks flagged" gh main

# Each push must carry something new, or git never calls the hook.
setmain "$(pub_commit "$tip" "clean update" b.txt "b")"
ENVX="XDG_CONFIG_HOME=$tmp/emptycfg"
try_push "P14 list missing, public remote" block "not found" gh main
try_push "P15 list missing, Forgejo (pull-only)" block "not found" fj main
ENVX=

# P16/P23 test "this remote gets the public rules", so they push the archived
# history: unchecked, it would land; the public rules must block it. (A clean
# main would pass either way, proving nothing.)
setmain "$(git rev-parse archive)"
try_push "P16 push straight to a URL" block "(direct URL)" "$tmp/gh.git" main:main
git tag -f t1 "$tip" >/dev/null
try_push "P17 tag to public remote" block "only branches" gh refs/tags/t1

# Fresh clean commits, so there's always something new for the hook to judge.
mv "$tmp/hooks/public-root" "$tmp/public-root.bak"
setmain "$(pub_commit "$tip" "clean 18" c18.txt "c")"
try_push "P18 pinned root file missing" block "nothing may go public yet" gh main
echo "not-a-sha" > "$tmp/hooks/public-root"
setmain "$(pub_commit "$tip" "clean 19" c19.txt "c")"
try_push "P19 pinned root file malformed" block "nothing may go public yet" gh main
mv "$tmp/public-root.bak" "$tmp/hooks/public-root"

# Fail-closed: run the hook directly (git puts its own exec dir first in PATH
# for hooks, which would bypass a fake git), with one tool broken at a time.
printf '#!/bin/sh\n[ "$1" = grep ] && exit 128\nexec %s "$@"\n' "$realgit" > "$tmp/fakegit/git"
printf '#!/bin/sh\ncase "$*" in *"-i -F -f"*) exit 2 ;; esac\nexec %s "$@"\n' "$realgrep" > "$tmp/fakegrep/grep"
chmod +x "$tmp/fakegit/git" "$tmp/fakegrep/grep"
line="refs/heads/main $(git rev-parse main) refs/heads/main $ZERO"

out=$(printf '%s\n' "$line" | sh "$tmp/hooks/pre-push" gh "$tmp/gh.git" 2>&1); rc=$?
report "P20 direct run baseline, real tools" pass "$rc" "$out" - no
out=$(printf '%s\n' "$line" | PATH="$tmp/fakegit:$PATH" sh "$tmp/hooks/pre-push" gh "$tmp/gh.git" 2>&1); rc=$?
report "P21 git grep errors -> block" block "$rc" "$out" "check failed to run" no
out=$(printf '%s\n' "$line" | PATH="$tmp/fakegrep:$PATH" sh "$tmp/hooks/pre-push" gh "$tmp/gh.git" 2>&1); rc=$?
report "P22 grep errors -> block" block "$rc" "$out" "check failed to run" no

# Forgejo gets every public rule, despite its leftover trust setting.
setmain "$(git rev-parse archive)"
try_push "P23 archived history to Forgejo" block "pinned public root" fj main
try_push "P24 branch renamed, to Forgejo" block "must keep its name" fj feature:other

# Last: deleting the remote branch publishes nothing, so it's allowed.
try_push "P25 delete remote branch" pass - gh :main

# gitleaks prints the host of `origin` ("Unknown SCM platform ... host=..."),
# which for the real repo is the private domain. Give the clone an origin whose
# host contains a listed string (built at runtime) and require a clean push's
# output not to leak it.
git remote add origin "ssh://git@git.$first.example:2222/x/dotfiles.git"
setmain "$(pub_commit "$tip" "clean 26" c26.txt "c")"
try_push "P26 origin host not echoed by gitleaks" pass "scanning" gh main
git remote remove origin

# Every list entry, not just the first and last: each in a folder name and the
# file inside it. Every reported path must come out fully masked, whatever
# characters the entry has (an entry with ":" once cut a path short and printed
# part of itself, which the whole-entry leak check can't see).
n=0
set --
while IFS= read -r p; do
  [ -z "$p" ] && continue
  n=$((n + 1)); set -- "$@" "e$n-$p/f.txt" "z $p"
done <<ENTRIES
$(active)
ENTRIES
setmain "$(pub_commit "$tip" "every entry" "$@")"
before=$(remotes_state)
out=$(git push -q --force gh main 2>&1); rc=$?
changed=no; [ "$before" != "$(remotes_state)" ] && changed=yes
bad=$(printf '%s\n' "$out" | LC_ALL=C grep -a '^    e' | LC_ALL=C grep -avE '^    e[0-9]+-\*\*\*/f\.txt(:1)?$')
mark="MASK-OK"; [ -n "$bad" ] && mark="MASK-BAD"
report "P27 every entry in dir name + content" block "$rc" "$out
$mark" "MASK-OK" "$changed"

# Work branches get every rule main gets.
git update-ref refs/heads/old-work "$(git rev-parse archive)"
try_push "P28 work branch on archived history" block "pinned public root" gh old-work
git update-ref refs/heads/feature "$(pub_commit "$tip" "work 2" w2.txt "y $last")"
try_push "P29 private string on a work branch" block "w2.txt:1" gh feature

# Per remote: a commit already on Forgejo (Renovate's, merged there) is still
# new to GitHub, so pushing it to GitHub must scan it. Put a leaking commit on
# fj bypassing the hook (as Renovate's server-side merge would), then push the
# same commit to gh.
leaky=$(pub_commit "$tip" "renovate-style" r.txt "r $first")
setmain "$leaky"
git push -q --force --no-verify fj main 2>/dev/null
try_push "P30 on Forgejo already, new to GitHub" block "r.txt:1" gh main

# Allowed commit emails (~/.config/git/private-strings-allow): an exact
# address passes as author email, nowhere else. A config dir of its own, with
# the real list linked in, so the tests don't depend on the real allow file.
mkdir -p "$tmp/allowcfg/git" "$tmp/noallowcfg/git"
ln -s "$list" "$tmp/allowcfg/git/private-strings"
ln -s "$list" "$tmp/noallowcfg/git/private-strings"
okmail="12345678+$first@users.noreply.github.com"
printf '# allowed\n%s\n' "$okmail" > "$tmp/allowcfg/git/private-strings-allow"
ENVX="XDG_CONFIG_HOME=$tmp/allowcfg"
AUTHOR_EMAIL="$okmail"
setmain "$(pub_commit "$tip" "allowed author 31" e31.txt "e")"
try_push "P31 allowed address as author email" pass "scanning" gh main
AUTHOR_EMAIL=$(printf '%s' "$okmail" | tr '[:lower:]' '[:upper:]')
setmain "$(pub_commit "$tip" "allowed author 32" e32.txt "e")"
try_push "P32 allowed address, other case" pass "scanning" gh main
AUTHOR_EMAIL="x$okmail"
setmain "$(pub_commit "$tip" "near miss 33" e33.txt "e")"
try_push "P33 longer address containing it" block "author/committer/message" gh main
AUTHOR_EMAIL=
setmain "$(pub_commit "$tip" "mail me at $okmail" e34.txt "e")"
try_push "P34 allowed address in the message" block "author/committer/message" gh main
setmain "$(pub_commit "$tip" "content 35" e35.txt "mail $okmail")"
try_push "P35 allowed address in file content" block "e35.txt:1" gh main
ENVX="XDG_CONFIG_HOME=$tmp/noallowcfg"
AUTHOR_EMAIL="$okmail"
setmain "$(pub_commit "$tip" "no allow file 36" e36.txt "e")"
try_push "P36 same address, no allow file" block "author/committer/message" gh main
ENVX="XDG_CONFIG_HOME=$tmp/allowcfg"
chmod 000 "$tmp/allowcfg/git/private-strings-allow"
setmain "$(pub_commit "$tip" "unreadable 37" e37.txt "e")"
if [ -r "$tmp/allowcfg/git/private-strings-allow" ]; then
  echo "SKIP P37 (running as root: can't make the allow file unreadable)"
else
  try_push "P37 allow file unreadable" block "could not read" gh main
fi
chmod 600 "$tmp/allowcfg/git/private-strings-allow"
AUTHOR_EMAIL=
ENVX=

echo "=== $((total - fails))/$total passed"
[ "$fails" -eq 0 ]
