#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────
# Claude Config Installer (MOD-004 lifecycle contract)
# Manages global skills, workspace skills, and managed AGENTS.md blocks
# Usage:
#   ./install.sh                    # install or update
#   ./install.sh --global-only      # only global skills
#   ./install.sh --workspace-only   # only workspace skills + AGENTS.md
#   ./install.sh --uninstall        # remove managed skills & AGENTS.md managed blocks
#   ./install.sh --rollback         # restore the latest pre-install backup snapshot
#   ./install.sh --dry-run          # preview without writing
# ─────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GLOBAL_SKILLS_DIR="${GLOBAL_SKILLS_DIR:-$HOME/.claude/skills}"
CURSOR_SKILLS_DIR="${CURSOR_SKILLS_DIR:-$HOME/.cursor/skills}"
WORKSPACE_ROOT="${WORKSPACE_ROOT:-$HOME/project}"
STATE_DIR="${CLAUDE_CONFIG_STATE_DIR:-$HOME/.claude-config-state}"
BACKUP_DIR="$STATE_DIR/backups/$(date -u +%Y%m%dT%H%M%SZ)-$$"
MANIFEST_FILE="$STATE_DIR/installed-skills.txt"

MANAGED_START="<!-- >>> claude-config managed block >>> -->"
MANAGED_END="<!-- <<< claude-config managed block <<< -->"

DRY_RUN=false
GLOBAL_ONLY=false
WORKSPACE_ONLY=false
ACTION="install"

for arg in "$@"; do
  case "$arg" in
    --dry-run)        DRY_RUN=true ;;
    --global-only)    GLOBAL_ONLY=true ;;
    --workspace-only) WORKSPACE_ONLY=true ;;
    --uninstall)      ACTION="uninstall" ;;
    --rollback)       ACTION="rollback" ;;
    --help|-h)
      sed -n '4,14p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
  esac
done

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log()  { echo -e "${GREEN}✓${NC} $1"; }
info() { echo -e "${CYAN}→${NC} $1"; }
warn() { echo -e "${YELLOW}⚠${NC} $1"; }

backup_if_exists() {
  local target="$1" rel="$2"
  if [ -e "$target" ] && ! $DRY_RUN; then
    local snap="$BACKUP_DIR/$rel"
    mkdir -p "$(dirname "$snap")"
    cp -a "$target" "$snap"
  fi
}

record_managed_path() {
  local target="$1"
  $DRY_RUN && return 0
  mkdir -p "$STATE_DIR"
  if [ ! -f "$MANIFEST_FILE" ] || ! grep -Fxq "$target" "$MANIFEST_FILE"; then
    printf '%s\n' "$target" >> "$MANIFEST_FILE"
  fi
}

copy_skill_dir() {
  local src="$1" dst_parent="$2"
  local name dst rel
  name="$(basename "$src")"
  dst="$dst_parent/$name"
  rel="${dst#/}"
  if $DRY_RUN; then
    info "[DRY RUN] cp -r $src/ → $dst/"
  else
    mkdir -p "$dst_parent"
    backup_if_exists "$dst" "$rel"
    rm -rf "$dst"
    cp -r "$src" "$dst"
    record_managed_path "$dst"
    log "$name/ → $dst/"
  fi
}

upsert_managed_agents_md() {
  local src="$1" dst="$2"
  local rel="${dst#/}"
  if $DRY_RUN; then
    info "[DRY RUN] update managed block in $dst from $src"
    return 0
  fi
  mkdir -p "$(dirname "$dst")"
  backup_if_exists "$dst" "$rel"

  local body
  body="$(cat "$src")"
  if [ ! -f "$dst" ]; then
    printf '%s\n%s\n%s\n' "$MANAGED_START" "$body" "$MANAGED_END" > "$dst"
  elif grep -Fq "$MANAGED_START" "$dst" && grep -Fq "$MANAGED_END" "$dst"; then
    python3 - "$dst" "$src" "$MANAGED_START" "$MANAGED_END" <<'PY'
import sys, pathlib
dst_p, src_p, start, end = sys.argv[1:5]
orig = pathlib.Path(dst_p).read_text(encoding="utf-8")
body = pathlib.Path(src_p).read_text(encoding="utf-8").rstrip("\n")
s_idx = orig.index(start)
e_idx = orig.index(end, s_idx) + len(end)
updated = orig[:s_idx] + f"{start}\n{body}\n{end}" + orig[e_idx:]
pathlib.Path(dst_p).write_text(updated, encoding="utf-8")
PY
  else
    printf '\n%s\n%s\n%s\n' "$MANAGED_START" "$body" "$MANAGED_END" >> "$dst"
  fi
  record_managed_path "$dst"
  log "AGENTS.md (managed block) → $dst"
}

remove_managed_agents_block() {
  local dst="$1"
  [ -f "$dst" ] || return 0
  if grep -Fq "$MANAGED_START" "$dst" && grep -Fq "$MANAGED_END" "$dst"; then
    python3 - "$dst" "$MANAGED_START" "$MANAGED_END" <<'PY'
import sys, pathlib
dst_p, start, end = sys.argv[1:4]
orig = pathlib.Path(dst_p).read_text(encoding="utf-8")
s_idx = orig.index(start)
e_idx = orig.index(end, s_idx) + len(end)
before = orig[:s_idx].rstrip("\n")
after = orig[e_idx:].lstrip("\n")
parts = [p for p in (before, after) if p]
new_text = ("\n\n".join(parts) + "\n") if parts else ""
if new_text:
    pathlib.Path(dst_p).write_text(new_text, encoding="utf-8")
else:
    pathlib.Path(dst_p).unlink()
PY
    log "removed managed block from $dst"
  fi
}

install_global_skills() {
  echo ""
  echo "═══ Global Skills → $GLOBAL_SKILLS_DIR"
  if ! $DRY_RUN; then mkdir -p "$GLOBAL_SKILLS_DIR"; fi
  for dir in "$SCRIPT_DIR/global-skills"/*/; do
    [ -d "$dir" ] && copy_skill_dir "$dir" "$GLOBAL_SKILLS_DIR"
  done

  echo ""
  echo "═══ Global Skills → $CURSOR_SKILLS_DIR (cursor mirror)"
  if ! $DRY_RUN; then mkdir -p "$CURSOR_SKILLS_DIR"; fi
  for dir in "$SCRIPT_DIR/global-skills"/*/; do
    [ -d "$dir" ] && copy_skill_dir "$dir" "$CURSOR_SKILLS_DIR"
  done
}

install_workspace() {
  local name="$1"
  local workspace_path="$WORKSPACE_ROOT/$name"
  echo ""
  echo "═══ $name → $workspace_path"
  if [ ! -d "$workspace_path" ]; then
    warn "$workspace_path does not exist — skipping $name"
    return
  fi

  local agents_src="$SCRIPT_DIR/$name/AGENTS.md"
  [ -f "$agents_src" ] && upsert_managed_agents_md "$agents_src" "$workspace_path/AGENTS.md"

  local skills_src="$SCRIPT_DIR/$name/skills"
  local skills_dst="$workspace_path/.claude/skills"
  if [ -d "$skills_src" ]; then
    if ! $DRY_RUN; then mkdir -p "$skills_dst"; fi
    for dir in "$skills_src"/*/; do
      [ -d "$dir" ] && copy_skill_dir "$dir" "$skills_dst"
    done
  fi
}

run_uninstall() {
  echo "Claude Config Uninstall"
  if [ ! -f "$MANIFEST_FILE" ]; then
    warn "No install manifest at $MANIFEST_FILE — nothing managed to uninstall."
    return 0
  fi
  while IFS= read -r target; do
    [ -n "$target" ] || continue
    if [ "$(basename "$target")" = "AGENTS.md" ]; then
      if $DRY_RUN; then info "[DRY RUN] remove managed block from $target"; else remove_managed_agents_block "$target"; fi
    elif [ -d "$target" ]; then
      if $DRY_RUN; then info "[DRY RUN] rm -rf $target"; else rm -rf "$target" && log "removed $target"; fi
    fi
  done < "$MANIFEST_FILE"
  if ! $DRY_RUN; then rm -f "$MANIFEST_FILE"; fi
}

run_rollback() {
  echo "Claude Config Rollback"
  local backups_root="$STATE_DIR/backups"
  local latest=""
  if [ -d "$backups_root" ]; then
    latest="$(find "$backups_root" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1 || true)"
  fi
  if [ -z "$latest" ]; then
    warn "No backup snapshot found under $backups_root."
    return 1
  fi
  info "Restoring backup from $latest"
  if $DRY_RUN; then
    info "[DRY RUN] would restore files from $latest"
    return 0
  fi
  while IFS= read -r -d '' file; do
    local rel="${file#"$latest"/}"
    local dest="/$rel"
    mkdir -p "$(dirname "$dest")"
    cp -af "$file" "$dest"
    log "restored $dest"
  done < <(find "$latest" -type f -print0)
}

case "$ACTION" in
  uninstall)
    run_uninstall
    exit 0
    ;;
  rollback)
    run_rollback
    exit 0
    ;;
  install)
    echo "Claude Config Installer"
    echo "Script dir:     $SCRIPT_DIR"
    echo "Workspace root: $WORKSPACE_ROOT"
    $DRY_RUN && echo "Mode:           DRY RUN (no files will be written)"
    echo ""
    if ! $WORKSPACE_ONLY; then install_global_skills; fi
    if ! $GLOBAL_ONLY; then
      install_workspace "trading-workspace"
      install_workspace "ai-workspace"
    fi
    if ! $DRY_RUN && [ -d "$BACKUP_DIR" ]; then
      info "Backup saved at $BACKUP_DIR"
    fi
    ;;
esac
