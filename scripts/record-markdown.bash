#!/usr/bin/env bash
# Record assets/markdown.gif in WezTerm, because VHS cannot draw the image preview.
# The window opens on a private Xvfb display, away from the desktop session.
# Run it through scripts/record.bash, which installs the plugins and the Go parser.
# Requires WezTerm, Xvfb, FFmpeg and the Mononoki Nerd Font.

set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

readonly OUTPUT="assets/markdown.gif"
readonly FPS=20

tmp=""
pids=()
cli=()

cleanup() {
  # Some of the processes can have exited already.
  kill "${pids[@]}" 2>/dev/null || true
  # FFmpeg reads from the directory until it exits.
  wait
  rm -rf -- "${tmp}"
}

# Poll for up to ten seconds until the command succeeds.
await() {
  for _ in {1..100}; do
    "$@" && return
    sleep 0.1
  done
  echo "Timed out: $*" >&2
  return 1
}

socket() {
  local found=("${tmp}"/wezterm/gui-sock-*)
  [[ -S "${found[0]}" ]] && printf '%s\n' "${found[0]}"
}

shows() {
  [[ "$("${cli[@]}" get-text --pane-id 0)" == *"$1"* ]]
}

hides() {
  ! shows "$1"
}

keys() {
  "${cli[@]}" send-text --no-paste --pane-id 0 "$1"
}

main() {
  local program
  for program in Xvfb wezterm ffmpeg; do
    if ! command -v "${program}" >/dev/null; then
      echo "Install ${program} first." >&2
      return 1
    fi
  done

  tmp="$(mktemp -d)"
  trap cleanup EXIT

  # Xvfb selects a free display and maps its screen to a file in the directory.
  Xvfb -displayfd 3 -screen 0 1200x760x24 -fbdir "${tmp}" -nolisten tcp 3>"${tmp}/display" 2>/dev/null &
  pids+=("$!")
  await test -s "${tmp}/display"

  # A clean environment keeps the window away from the terminal and the desktop of this shell.
  local run=(env -i "PATH=${PATH}" "HOME=${HOME}" "LANG=${LANG:-C.UTF-8}" "TERM=xterm-256color"
    "TMPDIR=${tmp}" "XDG_RUNTIME_DIR=${tmp}" "DISPLAY=:$(<"${tmp}/display")")
  # A display without a window manager gives no focus, and WezTerm then draws a hollow cursor.
  # Hide the cursor. The cursor line shows the position.
  local hide_cursor='"+highlight Cursor blend=100" "+set guicursor+=a:Cursor/lCursor"'
  "${run[@]}" wezterm --config-file assets/tapes/wezterm.lua start --always-new-process --cwd "${PWD}" -- \
    bash --noprofile --norc -c \
    "source assets/tapes/env.bash && nvim +ReviewDemo '+edit +8 session_test.go' ${hide_cursor}" \
    >/dev/null 2>&1 &
  pids+=("$!")
  await socket >/dev/null
  cli=("${run[@]}" "WEZTERM_UNIX_SOCKET=$(socket)" wezterm cli --no-auto-start)
  await shows "Active ├"
  sleep 0.5

  # FFmpeg reads the screen file again for each frame.
  ffmpeg -v error -y -re -f image2 -loop 1 -framerate "${FPS}" -c:v xwd -i "${tmp}/Xvfb_screen0" \
    -c:v ffv1 "${tmp}/capture.mkv" </dev/null &
  local capture="$!"
  pids+=("${capture}")

  # Enter the discussion on line 8, go down to the attachment and preview it.
  sleep 2.5
  keys "j"
  sleep 1
  for _ in {1..12}; do
    keys "j"
    sleep 0.15
  done
  sleep 1
  keys "K"
  await shows "Review image"
  await hides "Loading image"
  sleep 3.5
  keys "q"
  sleep 1.5

  # FFmpeg reports its own interrupt as a failure. The next command fails if the capture is bad.
  kill -INT "${capture}"
  wait "${capture}" || true
  ffmpeg -v error -y -i "${tmp}/capture.mkv" \
    -vf "split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
    -loop 0 "${OUTPUT}"
}

main "$@"
