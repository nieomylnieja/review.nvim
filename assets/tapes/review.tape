# Read a discussion, then comment on a range of lines.
Output assets/review.gif
Require nvim
Source assets/tapes/settings.tape

Hide
Type "source assets/tapes/env.bash"
Enter
Ctrl+L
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

# Comment on lines 9 to 13.
Type "9GV4j"
Sleep 900ms
Type " ga"
Sleep 700ms
Type "Nice! This **range** now covers the `Expiring` status."
Sleep 600ms
Escape
Type ":w"
Sleep 500ms
Enter
Sleep 3s
