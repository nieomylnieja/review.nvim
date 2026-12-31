#!/usr/bin/env bash
# Render the tapes in assets/tapes to GIFs in assets, all in parallel.
# Pass names such as "review" to render only those GIFs.
# The "markdown" GIF has no tape. WezTerm records it, because VHS cannot draw images.
# Requires VHS, WezTerm, Xvfb, FFmpeg, a C compiler and the Mononoki Nerd Font.

set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

# The browser inside VHS can miss a font that fontconfig lists. Give it only the fonts it needs.
write_font_config() {
  local dir="$1" family file
  mkdir "${dir}/fonts"
  for family in "Mononoki Nerd Font Mono" "DejaVu Sans Mono"; do
    while IFS= read -r file; do
      cp -L -- "${file%:*}" "${dir}/fonts/"
    done < <(fc-list ":family=${family}" file)
  done
  if ! compgen -G "${dir}/fonts/Mononoki*" >/dev/null; then
    echo "Install the Mononoki Nerd Font first." >&2
    return 1
  fi
  cat >"${dir}/fonts.conf" <<XML
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig><dir>${dir}/fonts</dir><cachedir>${dir}/cache</cachedir></fontconfig>
XML
}

main() {
  local parser=.deps/tree-sitter-go
  ./scripts/install-deps.bash --recording
  [[ -f "${parser}/go.so" ]] ||
    cc -O2 -shared -fPIC -I "${parser}/src" -o "${parser}/go.so" "${parser}/src/parser.c"

  local tmp
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064 # Expand the path now, because it is local.
  trap "rm -rf -- '${tmp}'" EXIT
  write_font_config "${tmp}"
  export FONTCONFIG_FILE="${tmp}/fonts.conf"

  local names=("$@") name tape pids=() status=0 pid
  ((${#names[@]})) || names=(overview review threads markdown)
  for name in "${names[@]}"; do
    if [[ "${name}" == markdown ]]; then
      ./scripts/record-markdown.bash &
    else
      tape="assets/tapes/${name}.tape"
      vhs validate "${tape}"
      vhs --quiet "${tape}" &
    fi
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    wait "${pid}" || status=1
  done
  return "${status}"
}

main "$@"
