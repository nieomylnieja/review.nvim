#!/usr/bin/env bash
# Clone the pinned plugins that the standalone tests load.
# Pass --recording to add the colorscheme and the Go parser for the README GIFs.

set -euo pipefail

readonly DEPS_DIR=".deps"

deps=(
  "folke/trouble.nvim 2013559c707ee997a205b29fb21cdde058bb9ad7"
  "delphinus/md-render.nvim c5227b4cfcedaafabc8f0efe0b5606d635d085e3"
  "nvim-tree/nvim-tree.lua d0b8d652d3a776a29b09f9c14f87717e455c52f6"
  "nvim-tree/nvim-web-devicons a4ae0b8c865d28e45eb364168ec0548cc54ab82b"
  "lewis6991/gitsigns.nvim af9d944f1975414b5642cc189fb80af65f04d547"
)

install_dep() {
  local repo="$1" commit="$2"
  local dir="${DEPS_DIR}/${repo#*/}"
  if [[ "$(git -C "${dir}" rev-parse --verify --quiet HEAD 2>/dev/null)" == "${commit}" && -e "${dir}/.git" ]]; then
    return
  fi
  git init --quiet "${dir}"
  git -C "${dir}" fetch --quiet --depth 1 "https://github.com/${repo}.git" "${commit}"
  git -C "${dir}" -c advice.detachedHead=false checkout --quiet --force "${commit}"
  echo "Installed ${repo}"
}

main() {
  if [[ "${1:-}" == "--recording" ]]; then
    deps+=(
      "gbprod/nord.nvim 87394d4fc35c901bbe38326a78d31ab1ead826b6"
      "tree-sitter/tree-sitter-go 1547678a9da59885853f5f5cc8a99cc203fa2e2c"
    )
  fi
  mkdir -p "${DEPS_DIR}"
  local pids=() dep
  for dep in "${deps[@]}"; do
    # shellcheck disable=SC2086 # Each entry holds the repository and the commit.
    install_dep ${dep} &
    pids+=("$!")
  done
  local pid status=0
  for pid in "${pids[@]}"; do
    wait "${pid}" || status=1
  done
  return "${status}"
}

main "$@"
