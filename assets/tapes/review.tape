# Read a discussion, then comment on a range of lines with a diagram.
Output assets/review.gif
Require nvim
Source assets/tapes/settings.tape

# Delete the sample's pending comment, so that the selected lines carry no thread.
# The state directory keeps the deletion for the visible launch.
Hide
Type "source assets/tapes/env.bash && nvim +ReviewDemo"
Enter
Wait+Screen /Can we warn/
Type "12Gj"
Sleep 300ms
Type " gd"
Wait+Screen /Delete draft/
Type "1"
Enter
Sleep 300ms
Type ":qa"
Enter
Wait+Line /^\$\s*$/
Ctrl+L
Sleep 300ms
Show

Type "nvim +ReviewDemo"
Sleep 400ms
Enter
Wait+Screen /Can we warn/
Sleep 2.5s

# Walk through the discussion and return to the code.
Type "j"
Sleep 1s
Type@350ms "jjj"
Sleep 1.2s
Type "q"
Sleep 700ms

# Fold the discussions to make room for the new comment.
Type "zM"
Sleep 1.2s

# Select lines 12 and 13, then describe them with a diagram.
Type "12GV"
Sleep 700ms
Type "j"
Sleep 1.3s
Type " ga"
Sleep 700ms
Type@45ms "Should a **renewal** go back to `Active`?"
Enter
Type@45ms "```mermaid"
Enter
Type@45ms "flowchart LR"
Enter
Type@45ms "  Expiring -->|renew| Active"
Enter
Type@45ms "```"
Sleep 900ms
Escape
Type ":w"
Sleep 500ms
Enter
Wait+Screen /renew►/
Sleep 4s
