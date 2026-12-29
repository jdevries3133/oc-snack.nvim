#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$script_dir/.." && pwd)"
init="$script_dir/e2e-init.lua"
mode="interactive"
sandbox=0
target=""

usage() {
  cat <<EOF
Usage: $(basename "$0") [--sandbox] [directory]
       $(basename "$0") --check

Launch a clean Neovim instance with oc-snack.nvim loaded and these mappings:
  <leader>ap  submit a prompt (visual mode attaches the selection)
  <leader>as  select a session
  <leader>an  new session
  <leader>ao  open the web client
  <leader>av  view the session timeline in the current window
  <leader>az  zoing (prompt in a new worktree session)

The leader is set to Space for the e2e instance.

Options:
  --sandbox   Use a fresh temporary directory with a demo file
  --check     Run a headless smoke check instead of launching Neovim
  -h, --help  Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sandbox)
      sandbox=1
      shift
      ;;
    --check)
      mode="check"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      if [[ $# -gt 0 ]]; then
        target="$1"
        shift
      fi
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [[ -n "$target" ]]; then
        echo "Too many arguments" >&2
        usage >&2
        exit 2
      fi
      target="$1"
      shift
      ;;
  esac
done

if ! command -v nvim >/dev/null 2>&1; then
  echo "nvim was not found in PATH" >&2
  exit 1
fi

if [[ $sandbox -eq 1 ]]; then
  if [[ -n "$target" ]]; then
    echo "Cannot combine --sandbox with a directory argument" >&2
    exit 2
  fi
  target="$(mktemp -d "${TMPDIR:-/tmp}/oc-snack-e2e.XXXXXX")"
  cat >"$target/demo.txt" <<'EOF'
oc-snack.nvim e2e sandbox

Try visual mode: select these lines and press <leader>ap.
EOF
  echo "Sandbox directory: $target"
elif [[ -z "$target" ]]; then
  target="$root"
fi

if [[ ! -d "$target" ]]; then
  echo "Directory does not exist: $target" >&2
  exit 1
fi

target="$(cd "$target" && pwd)"

export OC_SNACK_E2E_ROOT="$root"
export OC_SNACK_E2E_CHECK="$script_dir/e2e-check.lua"
cd "$target"

if [[ "$mode" == "check" ]]; then
  exec nvim --headless --clean -u "$init" "+lua dofile(vim.env.OC_SNACK_E2E_CHECK)" "+qa!"
fi

exec nvim --clean -u "$init"
