# shellcheck shell=bash
# Give each recording a clean profile without drafts from an earlier run.
XDG_STATE_HOME="$(mktemp -d --tmpdir review-recording-XXXXXX)"
export XDG_STATE_HOME
export PS1='$ '
nvim() {
  command nvim -i NONE -u assets/tapes/init.lua "$@"
}
