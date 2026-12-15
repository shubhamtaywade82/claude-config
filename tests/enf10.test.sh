#!/usr/bin/env bash
# ENF-10 (NEMESIS_PROGRAM): prompt-layer knowledge contains no restated
# pack-owned command data. The pack (agentic-rails-pack) owns the Ruby
# verification argv; skills reference it by name (agentic-rails-pack#commands.*)
# instead of restating it.
#
# Scope: Markdown under global-skills/ and skills/ — the prompt layer.
# Executable scripts and CI templates (scripts/*.sh, ci/*.yml) are tooling
# behaviour or generated products, not restated documentation.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Pack-owned argv (stack-pack/agentic-rails-pack/pack.yml + profile.json).
PATTERN='bundle exec rubocop|bundle exec rspec|bundle exec brakeman|bundle exec bundle-audit|bundle-audit check'

fail=0
while IFS= read -r -d '' file; do
  if matches=$(grep -niE "$PATTERN" "$file"); then
    echo "ERROR: ${file#$ROOT/} restates pack-owned command data:" >&2
    echo "$matches" >&2
    fail=1
  fi
done < <(find "$ROOT/global-skills" "$ROOT/skills" -name '*.md' -print0 2>/dev/null)

if [ "$fail" -ne 0 ]; then
  echo "ENF-10 check failed: pack-owned command data restated in prompt layer" >&2
  exit 1
fi
echo "ENF-10 check passed: no restated pack command data in prompt layer."
