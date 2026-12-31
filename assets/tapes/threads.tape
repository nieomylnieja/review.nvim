# Browse the changed files and the discussions, then jump to a thread.
Output assets/threads.gif
Require nvim
Source assets/tapes/settings.tape

Hide
Type "source assets/tapes/env.bash && nvim +ReviewDemo"
Enter
Wait+Screen /Can we warn/
Sleep 500ms
Show
Sleep 800ms

# Show the tree, then hide the unchanged files.
Type " e"
Wait+Screen /policy.go/
Sleep 1.5s
Type "U"
Sleep 1.5s
Type " e"
Sleep 600ms

# List the threads and jump to the one with a diagram.
Type " gt"
Wait+Screen /new test covers/
Sleep 1.5s
Type "G"
Sleep 1.2s
Enter
Wait+Screen /Active ├/
Sleep 3s
