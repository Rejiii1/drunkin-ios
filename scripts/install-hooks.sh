#!/usr/bin/env bash
# Installs a pre-push hook that runs the personal-data scan.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
hook=.git/hooks/pre-push
cat > "$hook" <<'HOOK'
#!/usr/bin/env bash
exec "$(git rev-parse --show-toplevel)/scripts/scan-personal-data.sh"
HOOK
chmod +x "$hook"
echo "Installed $hook"
[ -f .personal-terms ] || echo "Tip: list private words (names, domains, hostnames) in .personal-terms, one per line. It's gitignored."
