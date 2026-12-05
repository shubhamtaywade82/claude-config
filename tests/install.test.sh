#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export GLOBAL_SKILLS_DIR="$TMP/home/.claude/skills"
export CURSOR_SKILLS_DIR="$TMP/home/.cursor/skills"
export WORKSPACE_ROOT="$TMP/workspaces"
export CLAUDE_CONFIG_STATE_DIR="$TMP/state"

mkdir -p "$WORKSPACE_ROOT/ai-workspace" "$WORKSPACE_ROOT/trading-workspace"
cat > "$WORKSPACE_ROOT/ai-workspace/AGENTS.md" <<'EOF'
# Custom User Header

Keep this custom rule intact.
EOF

# 1. Dry-run writes nothing
bash "$ROOT/install.sh" --dry-run
test ! -d "$GLOBAL_SKILLS_DIR"

# 2. First install writes skills and appends managed block while keeping user rules
bash "$ROOT/install.sh"
grep -q "Keep this custom rule intact." "$WORKSPACE_ROOT/ai-workspace/AGENTS.md"
grep -q "claude-config managed block" "$WORKSPACE_ROOT/ai-workspace/AGENTS.md"
test -d "$GLOBAL_SKILLS_DIR/code-review"

# 3. Idempotent re-install preserves user rules and backs up previous AGENTS.md
bash "$ROOT/install.sh"
COUNT="$(grep -c ">>> claude-config managed block >>>" "$WORKSPACE_ROOT/ai-workspace/AGENTS.md")"
test "$COUNT" -eq 1
grep -q "Keep this custom rule intact." "$WORKSPACE_ROOT/ai-workspace/AGENTS.md"

# 4. Rollback restores prior AGENTS.md backup
bash "$ROOT/install.sh" --rollback
grep -q "Keep this custom rule intact." "$WORKSPACE_ROOT/ai-workspace/AGENTS.md"

# 5. Uninstall removes managed skills & managed block while keeping user rules intact
bash "$ROOT/install.sh"
bash "$ROOT/install.sh" --uninstall
grep -q "Keep this custom rule intact." "$WORKSPACE_ROOT/ai-workspace/AGENTS.md"
! grep -q "claude-config managed block" "$WORKSPACE_ROOT/ai-workspace/AGENTS.md"
test ! -d "$GLOBAL_SKILLS_DIR/skill-writer"

echo "claude-config lifecycle test passed"
