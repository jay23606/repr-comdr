#!/usr/bin/env bash
# Build the game on a dev workstation and get it ready for testing.
#
#   scripts/dev-build.sh                 pull, test, build, import, Godot tests
#   scripts/dev-build.sh --run           ... and then start the game
#   scripts/dev-build.sh --no-pull       skip `git pull`
#   scripts/dev-build.sh --install-godot download Godot into ~/.local if missing
#
# Godot is taken from $GODOT, then `godot` on PATH, then ~/.local/bin/godot.
set -euo pipefail

GODOT_VERSION="4.8-stable"   # keep in sync with .github/workflows/ci.yml
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PULL=1 RUN=0 INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --no-pull) PULL=0 ;;
    --run) RUN=1 ;;
    --install-godot) INSTALL=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

install_godot() {
  local base="https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}"
  local file="Godot_v${GODOT_VERSION}_linux.x86_64"
  local dest="$HOME/.local/opt/godot" tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  step "Downloading Godot ${GODOT_VERSION} into $dest"
  curl -fsSL -o "$tmp/$file.zip" "$base/$file.zip"
  curl -fsSL -o "$tmp/SHA512-SUMS.txt" "$base/SHA512-SUMS.txt"
  (cd "$tmp" && grep " $file.zip\$" SHA512-SUMS.txt | sha512sum -c -) || die "checksum mismatch"
  mkdir -p "$dest" "$HOME/.local/bin"
  unzip -qo "$tmp/$file.zip" -d "$dest"
  ln -sf "$dest/$file" "$HOME/.local/bin/godot"
}

find_godot() {
  if [[ -n "${GODOT:-}" ]]; then echo "$GODOT"; return; fi
  if command -v godot >/dev/null; then command -v godot; return; fi
  if [[ -x "$HOME/.local/bin/godot" ]]; then echo "$HOME/.local/bin/godot"; return; fi
  return 1
}

# 1. Fresh sources
if (( PULL )); then
  step "git pull ($(git rev-parse --abbrev-ref HEAD))"
  if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    echo "Working tree has local changes, skipping pull."
  elif ! git rev-parse --abbrev-ref '@{upstream}' >/dev/null 2>&1; then
    echo "Branch has no upstream, skipping pull."
  else
    # fetch + explicit merge: plain `git pull` has failed here with
    # "Cannot fast-forward to multiple branches".
    git fetch --quiet
    git merge --ff-only '@{upstream}'
  fi
fi
echo "Commit: $(git log --oneline -1)"

# 2. Rust core + GDExtension
step "cargo test --workspace"
cargo test --workspace
step "cargo build -p repr-godot"
cargo build -p repr-godot

# 3. Godot
GODOT_BIN="$(find_godot)" || {
  if (( INSTALL )); then install_godot; GODOT_BIN="$HOME/.local/bin/godot"
  else die "Godot not found. Run with --install-godot or set GODOT=/path/to/godot"; fi
}
echo "Godot: $GODOT_BIN ($("$GODOT_BIN" --version))"

step "Godot import (registers the extension)"
# Known issue (docs/architecture.md): the headless editor may segfault on
# shutdown after a successful import. Tolerate the exit code, check the result.
"$GODOT_BIN" --headless --path game --import >/dev/null 2>&1 || echo "import exited with $? (known shutdown crash)"
grep -q "repr_comdr.gdextension" game/.godot/extension_list.cfg || die "extension not registered"

step "Godot integration tests"
"$GODOT_BIN" --headless --path game -s res://tests/run_tests.gd

step "Smoke test: main scene runs headless for 120 frames"
"$GODOT_BIN" --headless --path game --quit-after 120 2>&1 | grep -iE 'error|panic' && die "errors in main scene" || true

printf '\n\033[1;32mReady for testing.\033[0m Start the game with:\n  %s --path %s/game\n' "$GODOT_BIN" "$ROOT"

if (( RUN )); then
  step "Starting the game"
  exec "$GODOT_BIN" --path game
fi
