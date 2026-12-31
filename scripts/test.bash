#!/usr/bin/env bash
# Run each standalone test in its own Neovim process, all in parallel.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
readonly ROOT

main() {
  local tmp
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064 # Expand the path now, because it is local.
  trap "rm -rf -- '${tmp}'" EXIT

  local tests=("${ROOT}"/tests/standalone/*.lua) pids=() file name
  for file in "${tests[@]}"; do
    name="$(basename "${file}" .lua)"
    mkdir "${tmp}/${name}"
    TEST_FILE="${file}" \
      XDG_CONFIG_HOME="${tmp}/${name}/config" \
      XDG_DATA_HOME="${tmp}/${name}/data" \
      XDG_STATE_HOME="${tmp}/${name}/state" \
      timeout 60 nvim --headless -i NONE \
      -u "${ROOT}/tests/minimal_init.lua" \
      -c "luafile ${ROOT}/tests/run.lua" >"${tmp}/${name}.log" 2>&1 &
    pids+=("$!")
  done

  local i status=0
  for i in "${!tests[@]}"; do
    name="$(basename "${tests[${i}]}" .lua)"
    if wait "${pids[${i}]}"; then
      echo "PASS: ${name}"
    else
      status=1
      echo "FAIL: ${name}" >&2
      cat "${tmp}/${name}.log" >&2
    fi
  done
  return "${status}"
}

main "$@"
