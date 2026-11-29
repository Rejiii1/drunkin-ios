#!/usr/bin/env bash
# Fails if anything staged/tracked (or any commit message or author) looks like
# personal data: private IPs, emails, home or NAS paths, keys and tokens, plus
# any private terms listed in .personal-terms (gitignored, one per line) or in
# the PERSONAL_TERMS environment variable (newline or comma separated).
#
# Run before every push:  scripts/scan-personal-data.sh
# Install as a pre-push hook:  scripts/install-hooks.sh
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"

self=':(exclude)scripts/scan-personal-data.sh'
found=0

lc() { tr '[:upper:]' '[:lower:]'; }

report() {
  echo "✗ $1"
  echo "$2" | sed 's/^/    /'
  found=1
}

check() {
  local label="$1" pattern="$2" out
  out=$(git grep --cached -nIE -e "$pattern" -- . "$self" 2>/dev/null || true)
  [ -n "$out" ] && report "$label" "$out"
}

check "Private IPv4 address" '(^|[^0-9.])(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)'
check "Home or NAS path" '(/mnt/|/media/[a-z]|[A-Za-z]:\\\\?Users\\\\?|/Users/[A-Za-z]|/home/[a-z])'
check "Private key" '-----BEGIN [A-Z ]*PRIVATE KEY-----'
check "GitHub token" '(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})'
check "AWS key" 'AKIA[0-9A-Z]{16}'
check "Secret assignment" '(password|passwd|secret|api_?key|token)[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"'$({]{8,}'

emails=$(git grep --cached -nIoE '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' -- . "$self" 2>/dev/null \
  | grep -viE '@(example\.(com|org|net)|users\.noreply\.github\.com)$' || true)
[ -n "$emails" ] && report "Email address (redacted)" "$(echo "$emails" | sed -E 's/:(.)[^:]*@[^@]*$/:\1***@***/')"

terms=$(mktemp)
trap 'rm -f "$terms"' EXIT
{ [ -f .personal-terms ] && cat .personal-terms; printf '%s\n' "${PERSONAL_TERMS:-}" | tr ',' '\n'; } \
  | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^#' | grep -v '^$' | lc > "$terms" || true

if [ -s "$terms" ]; then
  out=$(git grep --cached -nIiF -f "$terms" -- . 2>/dev/null || true)
  [ -n "$out" ] && report "Private term" "$out"
  if git rev-parse --verify -q HEAD >/dev/null; then
    # Committer names are not checked: GitHub records the repo owner as committer when
    # they merge on github.com, which the owner accepted. Author names and messages are.
    # Commits whose author names were reviewed and accepted (messages are still scanned).
    allowed=$(grep -Eo '^[0-9a-f]{40}' scripts/scan-allowed-commits 2>/dev/null | paste -sd'|' -)
    log=$(git log --all --format='%H %an%n%B' | { if [ -n "$allowed" ]; then grep -Ev "^($allowed) "; else cat; fi; })
    out=$(echo "$log" | lc | grep -F -f "$terms"); rc=$?
    [ "$rc" -gt 1 ] && { echo "✗ grep failed (exit $rc) while scanning history"; exit 2; }
    [ -n "$out" ] && report "Private term in commit history" "$out"
  fi
fi

if git rev-parse --verify -q HEAD >/dev/null; then
  out=$(git log --all --format='%ae%n%ce' | sort -u | grep -viE '@(users\.noreply\.github\.com|example\.com)$|^noreply@github\.com$' || true)
  [ -n "$out" ] && report "Commit author/committer email that isn't a noreply address (redacted)" "$(echo "$out" | sed -E 's/^(.).*@.*$/***@***/')"
fi

if [ "$found" -ne 0 ]; then
  echo
  echo "Personal-data scan failed. Remove the data (and rewrite any commits that contain it) before pushing."
  exit 1
fi
echo "✓ Personal-data scan passed ($(git ls-files | wc -l | tr -d ' ') tracked files, $(wc -l < "$terms" | tr -d ' ') private terms)."
