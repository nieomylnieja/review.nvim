# Scroll through every changed file in one buffer.
Output assets/overview.gif
Require nvim
Source assets/tapes/settings.tape

Hide
Type "source assets/tapes/env.bash && nvim +ReviewDemo"
Enter
Wait+Screen /Can we warn/
Sleep 500ms
Show
Sleep 800ms

Type " go"
Wait+Screen /expired.go/
Sleep 1.5s
Type "]f"
Sleep 1.2s
Type "]f"
Sleep 1.5s
Type@120ms "jjjjjjjjjjjj"
Sleep 2.5s
Type "zM"
Sleep 1.5s
Type "zR"
Sleep 1.5s
