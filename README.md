# review.nvim

Open a project or worktree as usual. Gitsigns identifies the worktree and
branch. The plugin checks GitHub in the background and shows blue bubbles
for unresolved threads and yellow ones for pending comments. With no open
PR, it shows pending comments saved for that branch.

On a bubble, press `Space g p` to read the thread in a floating window.
Press `q` or `Esc` to close it. For a multiline comment, use the first line.
`K` still opens LSP documentation on the source line.
Press `Space g t` to browse all discussions in Trouble without starting review mode.
Press `Space g u` to refresh comments, gutter signs and the open Trouble list.
If the lookup fails, the current comments stay visible.

Press `Space g r` to toggle full review mode. This also shows resolved threads.
You can start with an empty window in the worktree. Press `Space g u` to
refresh the review. The plugin does not poll GitHub.

On an open PR, run `:w` in a comment to save it to your pending GitHub review.
Only `Space g s` publishes the review, after you confirm. Use `:Review!`
from outside review mode to keep all comments local.

The same files stay open. Your LSP, Tree-sitter, Telescope, Gitsigns and source
keybindings keep working. Review mode leaves NvimTree open or closed as you
had it. Press `Space e` to open the full tree. The tree expands folders
with changed files. Your usual hidden-file and Git ignore filters still apply.

Each changed file has one status icon to the left of its file type icon.
The green plus means added, the red minus means deleted, the yellow dot
means modified and the blue arrow means moved or renamed. A moved file
keeps the arrow even if its contents changed. Unchanged files have no
status icon. Press `U` in the tree to show only changed files. Press it
again to return to the full tree.

Modified and renamed files have white names. New filenames are green.
Deleted files appear in their original folders with red, struck-through
names. File icons keep their usual colors.
If a whole folder was deleted, you can still expand and collapse it in the tree.
Press `Enter` on a deleted file to read its original contents, then `q` to return.
The preview uses a read-only buffer and leaves the checkout unchanged.
It requires the original text to be available locally.

![Sample review in an ordinary Go buffer with NvimTree](preview.png)

## Review a worktree

- `Space g r` or `:Review` checks the current branch with `gh pr view`.
  An open PR supplies its file list and review threads.
- With no open PR, the tree shows local changes since the merge base with the
  default branch, including staged, unstaged and untracked files.
  The plugin tries the local reference for `origin/HEAD`, then common main
  branch names and finally `HEAD`. It never fetches or checks out a branch.
- If GitHub is unavailable, the plugin warns you and uses the local comparison.
- `:Review!` skips GitHub. `:Review origin/release` selects a local base explicitly.
- Press `Space g u` in the source, a discussion, NvimTree or Trouble.
  The plugin reloads threads, saved drafts, file statuses and the inline diff.
  It keeps your source edits, discussion folds and tree filter.
  Finish any open draft first. If the PR lookup fails, the current review stays open.
- To switch branches, PRs or comparison bases, leave review mode and start it again.

The tree shows file statuses from the PR or the local comparison when
you start or refresh a review. Unsaved edits affect the inline diff only.

## Track viewed files on GitHub

On an open PR, press `Space g v` in the overview, a full file or NvimTree.
This toggles **Viewed** on GitHub for your account. It does not submit a review.
The overview and the left edge of NvimTree use the same markers.

- A green `✓` marks a viewed file.
- A yellow `↻` means the file changed since you viewed it.
- A blank space means you have not marked the file as viewed.

The overview shows your progress, such as `12/34 viewed`. When you mark a file
as viewed, the overview collapses it and leaves the cursor on its header.
Viewed filenames appear dimmed. Press `]f` to move to the next file or `za`
to inspect a file without changing its status. In a full file or NvimTree,
the cursor stays put.

Press `Space g u` to sync changes from GitHub. If a viewed file changed,
its diff reopens. After a timeout, refresh before you retry.
To update your progress, check out the current PR head in your worktree.
Local comparisons and demos do not use GitHub's viewed state.

## Scroll through the whole review

Press `Space g o` to open the overview in a separate tab. This starts review
mode if necessary. Scroll through all changed files with `j`, `k` or the
usual page motions. Each change includes three lines of context on each side.
The top bar shows the current path and file number.

| Key | Action |
| --- | --- |
| `]c`, `[c` | Jump to the next or previous change. |
| `]f`, `[f` | Jump to the next or previous file heading. |
| `za`, `zo`, `zc` | Toggle, open or close a file, a gap in the context or a discussion. |
| `zM`, `zR` | Collapse or expand the file sections. |
| `Space g a` | Comment on code, reply to a thread or edit your pending comment. |
| `Space g d` | Delete your selected pending comment after confirmation. |
| `Enter` | Open the full file in the original review tab or expand a gap. |
| `Space g o` | Return to your place in the overview from a file. |
| `q` | Close the overview and keep review mode active. |

Red rows use the original line numbers. Select consecutive lines on one
side of a change with `V` and press `Space g a` to comment on a range.
Write the comment with `:w`. A PR comment follows the same pending review
and confirmation rules as a comment in the full file.

For a PR, the overview compares the merge base with the PR head commit.
Local edits stay in the full file. On a branch without a PR, the overview
uses the working copy, including unsaved edits in listed files.
Press `Space g u` to refresh files and discussions.

The overview uses Tree-sitter for syntax colors. Press `Enter` to edit the
file, use LSP or open NvimTree with `Space e`. A deleted file opens read-only.
Binary files and revisions larger than 2 MiB show only a heading. Files
with more than 1,500 changed lines start folded unless they have discussions
or changed since you viewed them.

## Read the diff

Review mode highlights added lines in green. Red rows show removed text
above the replacement or at the gap where the deletion occurred.
Stronger shades of red and green show small edits within a line. When several
words change, the plugin groups them into phrases. Rewritten sentences,
very long lines and large replacements keep only the line tint.

Red rows show their original line numbers in the gutter. Your current code
keeps its usual relative numbers. Red rows do not change the file or its
undo history.

Use `j` or `k` to move onto a red row. Press `Space g a` to comment on that
original line. For a range, start on a red row, press `V`, select the other
deleted lines in the same block and press `Space g a`. Press `q` or `Esc` to
return to the source. You can also comment in a deleted file opened from the tree.

On a PR, `:w` saves the comment to your pending review on the original side
of the diff. If you deleted the lines only in your working copy, the draft
stays local. You can find discussions on deleted lines in Trouble.

Tree-sitter highlights deleted code using the original file for context.
If the language has no parser or highlight queries, the red rows still show
the diff. LSP semantic tokens apply only to the current file.

The comparison uses the merge base of the PR branches or the local base
described above. It includes unsaved edits in files on the review list.
After you leave Insert mode, the highlights follow your changes.
If the PR merge base is missing locally, you can still read the threads.
The plugin skips the comparison for existing files and does not fetch commits.
Turning review mode off clears the diff and keeps the usual review bubbles.

## Read and write comments

Each discussion has a shaded background and a vertical line in the number column.
Expanded comments use white text. Folded previews use gray italics like the timestamp.
Each comment has a header with the author, age and any status, such as
`@you 3h ago  ◇ pending`. The text starts on the next line. Edits preserve
the original creation time. Older drafts omit the age.

Write Markdown in the draft. After you save it, the discussion shows headings,
emphasis, links, tables, checklists, quotes and code. Neovim uses Tree-sitter
to highlight fenced code when the language parser is available. Edit the
comment to see the original Markdown again.

Use a `mermaid` code fence for a text diagram. The source stays visible while
the diagram loads. In a narrow window, a left-to-right flowchart can switch
to a vertical layout. If rendering fails or the diagram cannot fit, you keep
the source. Images load only when you request a preview.

A speech bubble beside the line number marks each discussion, even when folded.
The bubble and vertical border use blue for unresolved threads, gray for resolved
threads and yellow for threads with a pending comment.
For a block, the bubble marks the first line. The discussion appears below
the last line. Threads that start on the same line keep their own border
colors and share one bubble. It turns yellow if any comment
is pending and gray only when all threads are resolved.
The gutter can grow to two signs. Diagnostics take priority.

Press `j` from the code above a discussion or `k` from below to enter it.
Move through the comments with `j` and `k`. Continue past either end to return
to the code, or press `Esc` or `q` to return to the line you came from.
Use Visual mode and `y` to copy comment text. Counted motions such as `5j`
in the source still count code lines.

Bufferline keeps the source file selected while you read or edit a comment.
In Normal mode, comments, the `Space g p` popup and drafts use the source
window for navigation.

- Use `Ctrl-h`, `Ctrl-j`, `Ctrl-k` and `Ctrl-l` to move left, down, up and right.
  If there is no split in that direction, focus stays in the comment.
- Use `Shift-H` and `Shift-L` to switch to the previous or next buffer.

If you have unsaved changes in a draft, the editor hides it until you return to
that file in the same window. Your text and undo history stay intact.

Use normal fold commands on a discussion or its source line.

| Key | Action |
| --- | --- |
| `za`, `zo`, `zc` | Toggle, open or close the discussion. |
| `zA`, `zO`, `zC` | Apply the same action to every discussion on the line. |
| `zM`, `zR` | Close or open all discussions in the current file. |

Inside a discussion, these keys affect only review comments. Each discussion
has one fold level, so `zm` and `zr` also close and open all discussions.
In the source, `zM`, `zR`, `zm` and `zr` also act on native code folds.
On lines without comments, the local fold keys work as usual.

Press `Space g` inside a discussion or on its source line to see these actions.

| Key | Action |
| --- | --- |
| `Space g p` | Preview threads on a marked source line, even outside review mode. |
| `Space g o` | Open the overview or return to its saved position. |
| `Space g a` | Start a thread, reply or edit a comment. |
| `Space g d` | Delete the selected pending comment inside a discussion. |
| `Space g v` | Toggle the file's viewed status on GitHub. |
| `Space g s` | Submit a pending GitHub review after confirmation. |
| `Space g R` | Resolve or reopen a thread on GitHub immediately after confirmation. |
| `Space g f` | Toggle the discussions on this line and return to the source. |
| `Space g t` | Toggle all inline threads in Trouble, grouped by file. |
| `Space g u` | Refresh comments, or the full review when active. |
| `Space g i` | Preview an image in a floating window in WezTerm. |
| `Space g x` | Open the image externally. |
| `Space g r` | Leave review mode. |

`Space g t` toggles Trouble with one row per thread
across the PR, including pending, resolved and outdated threads.
The number after `↳` counts replies. Your quickfix and location lists stay intact.

- Press `Enter` on a filename to open it. Use `za` to fold or expand the group.
- Press `Enter` on a thread to jump to its first line. Press `o` to jump
  and close Trouble. Outside review mode, `Enter` previews discussions on
  deleted lines or missing files. In review mode, deleted files open read-only.
  For an outdated thread,
  the jump uses the old line number or the end of the file.
- Press `K` or `p` to preview a discussion with its replies on the normal
  editor background. Press `q` to return to the same row. The review list
  keeps its selection when you switch files.

Inside a discussion, `K` also opens the image preview. Press `Esc` or `q`
to return to the source line. On code, `K` still opens LSP hover.

Where you press `Space g a` determines what happens.

- On code or a Visual selection, start a new thread, even if the line already has comments.
- On your pending comment, press `1` to edit it or `2` to reply in the same thread.
  Press `Esc` to close the menu and stay on that comment.
- On a published comment, including your own, write a reply in that thread.

Use `j` and `k` to reach a comment. You can act on the header or body.
Each reply starts with a header such as `↳ @you 5h ago  ◇ pending ─────`.
A separate divider marks the next thread. Press `za` to collapse the thread to
one line with a preview of the first comment. Press `za` again to reopen it.
Write plain text in the draft. The reader adds `@username` and the timestamp.
Press `Enter` for another line. Press `Esc` and run `:w` to save the draft.
To discard unsaved changes, press `Esc`, then `q` or `:q`.

To delete a saved draft, move to its header or body and press `Space g d`.
Choose `Delete` to confirm or press `Esc` to stay on the comment. On a PR,
this removes the selected pending comment from GitHub. On a local draft it
discards only the local copy. Discarding a local edit restores the GitHub comment.

To comment on a block, select lines with `V` and press `Space g a`.
The draft opens below the last selected line. The code stays highlighted
while you read or edit that thread. When you return to the code, the
highlight clears. The header shows the range, such as `L14–L15`.
Characterwise (`v`) and blockwise (`Ctrl-v`) selections also cover whole lines.
Move to the comment to edit it.

A new draft opens directly under the line. It has its own buffer so that
source edits, undo history and saves stay separate. Ordinary `o`, `K`, `gd`,
`gx` and `:w` in a source file keep their usual behavior.

## Save and submit a GitHub review

The plugin uses the account signed in to `gh`. When you save a PR comment,
it keeps a local copy until GitHub confirms the write. It reuses your pending
review or creates one on the PR head commit. Replies go to the selected thread.

- `◇ local` means the plugin has no confirmation from GitHub.
- `◇ pending` on a PR means the comment belongs to your pending GitHub review.
- `Space g s` offers **Comment**, **Approve** and **Request changes**.
  Add a summary or press `Enter` to skip it. A request for changes requires
  a summary, as does a comment review with no pending comments.
  Check the PR number and comment count before you choose **Submit**.
  The confirmation defaults to **Cancel**.
- `Space g R` changes a thread's resolution separately from the review.
  When a line has several threads, move into the one you want first.

New comments must fit in one PR diff hunk. The plugin maps selected lines
back through local edits. It keeps your draft local if it cannot map the
selection, the PR changes, or GitHub fails to confirm the write.

To retry, press `Space g a` on the local draft, select **Edit** and run `:w`.
After a timeout, press `Space g u` to check GitHub first. If you
see both copies, use `Space g d` on the one marked `◇ local`.
The plugin blocks submission while you have local drafts or if the pending
comments on GitHub differ from the ones you loaded.

### Recover a detached draft

If a thread disappears or an edited comment is no longer pending, the draft
stays on disk. Press `Space g t` and look for **detached** in Trouble.
Older drafts without a file path appear under **Detached drafts**.

1. Press `K` or `p` to read the draft. Press `q` to return to the list.
2. Press `Space g a` on its row to copy the original Markdown to register `r`.
3. To reuse it, start a comment at the correct line. In Insert mode, press
   `Ctrl-r r` to paste. Check the text and save with `:w`.
4. In Trouble, press `Space g d` on the detached draft and confirm **Discard**.
   This removes only the local copy. You can also discard it without copying.

If the thread returns, refresh can reconnect the draft. Refresh never posts it.

## Try the Go sample

Run `nvim +ReviewDemo` or use `:ReviewDemo` with review mode off.
The demo opens [session.go](demo/session.go) in a small Go module.
It uses sample changes and threads and needs no GitHub connection.
If you already have a file open, the demo uses a separate tab.

- Press `j` to enter the discussion, then `K` to preview the
  [sample screenshot](session-expired.png). Press `Esc` to return.
  You can also press `Space g i` directly on the starting line.
- Press `j`, then `za` twice to fold and reopen the discussion.
  Try `zM` and `zR` before you press `q` to return to the source.
- Press `gd` on `idleTimeout` to jump to the unchanged [policy.go](demo/policy.go).
  Press `Ctrl-o` to return.
- Run `:edit +8 session_test.go` to see a Markdown comment with a Mermaid
  diagram, a checklist and the sample image. Press `j`, then `za` to fold it.
  Press `za` again and `K` to preview the image.
- Press `Space g a` and type a comment. Press `Esc` and run `:w` to save it locally.
- Press `Space e` to open the tree. Press `Enter` on `expired.go` above `go.mod`,
  then `q` to return. Press `U` to hide unchanged files such as `policy.go`.
- On line 12, add a draft next to the sample `@you` comment. Move to either
  comment and press `Space g a`, then `2` to reply. Save the reply and try `za`.
- Try `9GV4j` then `Space g a` to comment on lines 9 through 13.
- Press `Space g r` to toggle the review overlay.

Use `:ReviewDemo!` to attach sample threads to the cursor line in your own worktree.

## Scope of the prototype

Branches without a PR, local comparisons and demos keep all comments local.
The plugin stores drafts under `stdpath("state")/review.nvim/projects`,
separate for each worktree and PR, branch or demo.

When you open a file, the plugin maps PR lines through local edits.
It skips inline placement if it cannot identify the original line.
The plugin reads up to 100 comments per thread. If the pending review has
more than 100 comments, manage it on GitHub.

Use one Markdown image per comment line. HTTPS images load on demand.
The preview uses Neovim 0.12 or later, WezTerm, jq and FFmpeg.
An image that requires browser authentication may need `Space g x`.

## Rendering dependencies

The plugin declares [Trouble](https://github.com/folke/trouble.nvim) for the
thread list and [md-render.nvim](https://github.com/delphinus/md-render.nvim)
for Markdown in [lazy.lua](lazy.lua). It uses
[beautiful-mermaid](https://github.com/lukilabs/beautiful-mermaid)
in [package.json](package.json) for text diagrams. Bun installs the versions
in [bun.lock](bun.lock) and runs the diagram renderer in the background.
To restore the local packages, run `bun install --frozen-lockfile --ignore-scripts`
in the plugin directory.

## Verify with the personal profile

Run the test from the dotfiles root. It opens the Go module and the real Lua
configuration, uses temporary state and creates a temporary Git repository for branch tests.
It simulates GitHub responses and does not post comments.

```sh
nvim --headless -i NONE -c 'luafile /home/mh/projects/review.nvim/tests/profile.lua'
```
