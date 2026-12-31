set shell := ["bash", "-c"]

scripts_dir := "./scripts"
bash_files := "preview.bash scripts/*.bash .github/scripts/*.bash assets/tapes/*.bash"
print_step := 'printf -- "------\n%s...\n"'

# Print this help message
[private]
default:
    @just --list

# Activate developer environment using devbox, run `just install-devbox` first if you don't have devbox installed
activate:
    devbox shell

# Install devbox binary
install-devbox:
    @{{ print_step }} "Installing devbox"
    curl -fsSL https://get.jetpack.io/devbox | bash

# Update devbox managed package versions
update-devbox:
    @{{ print_step }} "Update packages managed by devbox"
    devbox update

# Install the Mermaid renderer and the plugins that the tests load
install-deps:
    @{{ print_step }} "Installing dependencies"
    bun install --frozen-lockfile --ignore-scripts
    {{ scripts_dir }}/install-deps.bash

# Run the standalone tests in a clean Neovim profile
test: install-deps
    @{{ print_step }} "Running standalone tests"
    {{ scripts_dir }}/test.bash

# Run the full suite against the maintainer's Neovim profile in ~/.dotfiles
test-profile:
    @{{ print_step }} "Running profile tests"
    cd ~/.dotfiles && nvim --headless -i NONE -c 'luafile {{ justfile_directory() }}/tests/profile.lua'

# Record the README GIFs. Requires VHS, WezTerm, Xvfb, FFmpeg, a C compiler and the Mononoki Nerd Font
record:
    @{{ print_step }} "Recording GIFs"
    {{ scripts_dir }}/record.bash

# Run all checks
check: check-format check-lint check-shell check-workflows check-spell check-trailing check-markdown

# Check the formatting of Lua and Bash files
check-format:
    @{{ print_step }} "Checking formatting"
    stylua --check .
    shfmt --indent 2 --diff {{ bash_files }}

# Run selene with the configuration defined in selene.toml
check-lint:
    @{{ print_step }} "Running selene"
    selene lazy.lua lua plugin tests

# Run shellcheck on Bash files
check-shell:
    @{{ print_step }} "Running shellcheck"
    shellcheck {{ bash_files }}

# Check GitHub workflows
check-workflows:
    @{{ print_step }} "Running actionlint"
    actionlint

# Check spelling, rules are defined in cspell.json. Ignore the personal cspell settings that CI does not have
check-spell:
    @{{ print_step }} "Verifying spelling"
    XDG_CONFIG_HOME=/dev/null cspell --no-progress --dot --gitignore '**/**'

# Check for trailing whitespaces in any of the projects' files
check-trailing:
    @{{ print_step }} "Looking for trailing whitespaces"
    {{ scripts_dir }}/check-trailing-whitespaces.bash

# Check markdown files for potential issues with markdownlint
check-markdown:
    @{{ print_step }} "Verifying Markdown files"
    markdownlint '**/*.md' --ignore node_modules

# Format files
format: format-lua format-bash format-just

# Format Lua files
format-lua:
    @{{ print_step }} "Formatting Lua files"
    stylua .

# Format Bash files
format-bash:
    @{{ print_step }} "Formatting Bash files"
    shfmt --indent 2 --write {{ bash_files }}

# Format justfile
format-just:
    @{{ print_step }} "Formatting justfile"
    just --fmt --unstable
