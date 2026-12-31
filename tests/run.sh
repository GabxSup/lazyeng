#!/usr/bin/env bash
# tests/run.sh — the whole test suite. No dependencies beyond bash, perl, awk, git.
#
#   bash tests/run.sh

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 1

pass=0
fail=0
failed_names=""

ok()   { pass=$((pass + 1)); printf '  \033[32mok\033[0m   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); failed_names="$failed_names\n  - $1"; printf '  \033[31mFAIL\033[0m %s\n' "$1"; [ $# -gt 1 ] && printf '       %s\n' "$2"; }
group() { printf '\n\033[1m%s\033[0m\n' "$1"; }

# assert_eq <name> <expected> <actual>
assert_eq() {
    if [ "$2" = "$3" ]; then ok "$1"; else
        bad "$1" "expected: [$2]  actual: [$3]"
    fi
}

assert_contains() {
    case $3 in
        *"$2"*) ok "$1" ;;
        *) bad "$1" "missing [$2] in $3" ;;
    esac
}

assert_exit() { # assert_exit <name> <expected code> <command...>
    name=$1; want=$2; shift 2
    "$@" >/dev/null 2>&1
    got=$?
    assert_eq "$name" "$want" "$got"
}

est_tokens() { # chars/4 heuristic used by build.sh --stats
    c=$(wc -c < "$1" | tr -d ' ')
    echo $((c / 4))
}

TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

# ── build ────────────────────────────────────────────────────────────────────
group "build"
assert_exit "build.sh runs" 0 ./build.sh
assert_exit "build.sh --check passes on a fresh build" 0 ./build.sh --check

missing=""
for f in system-prompt.md system-prompt-compact.md AGENTS.md CLAUDE.md GEMINI.md \
         copilot-instructions.md copilot/lazyeng.instructions.md \
         junie/AGENTS.md amazonq/lazyeng.md \
         CONVENTIONS.md cursor/lazyeng.mdc windsurf/lazyeng.md \
         cline/lazyeng.md skills/lazyeng/SKILL.md README.md \
         CURSOR.md WINDSURF.md COPILOT.md CLINE.md JUNIE.md AMAZONQ.md MUSE.md OPENCODE.md; do
    [ -s "dist/$f" ] || missing="$missing $f"
done
assert_eq "every adapter is generated and non-empty" "" "$missing"

# dist/ must be reproducible: a second build must not change anything.
before=$(find dist -type f -exec cksum {} + | sort)
./build.sh >/dev/null
after=$(find dist -type f -exec cksum {} + | sort)
assert_eq "build is deterministic" "$before" "$after"

# ── composition matrix ───────────────────────────────────────────────────────
group "composition"
assert_contains "AGENTS.md has agent mode" "## Agent mode" "$(cat dist/AGENTS.md)"
assert_contains "CLAUDE.md has agent mode" "## Agent mode" "$(cat dist/CLAUDE.md)"
assert_contains "AGENTS.md has precedence" "## Precedence" "$(cat dist/AGENTS.md)"
assert_contains "AGENTS.md has safety rails" "Irreversible needs a yes" "$(cat dist/AGENTS.md)"
assert_contains "SKILL.md is the full text" "## Library defaults" "$(cat dist/skills/lazyeng/SKILL.md)"
assert_contains "system-prompt.md is chat-focused" "## Library defaults" "$(cat dist/system-prompt.md)"
case $(cat dist/system-prompt.md) in
    *"## Agent mode"*) bad "chat prompt omits agent mode" "system-prompt.md should not tell a chat model about tools" ;;
    *) ok "chat prompt omits agent mode" ;;
esac

# ── adapter format validity ──────────────────────────────────────────────────
group "adapter formats"
assert_eq "cursor rule starts with frontmatter" "---" "$(head -1 dist/cursor/lazyeng.mdc)"
assert_contains "cursor rule is alwaysApply" "alwaysApply: true" "$(cat dist/cursor/lazyeng.mdc)"
assert_eq "windsurf rule starts with frontmatter" "---" "$(head -1 dist/windsurf/lazyeng.md)"
assert_contains "windsurf rule is always_on" "trigger: always_on" "$(cat dist/windsurf/lazyeng.md)"

# Junie: .junie/AGENTS.md — plain markdown, has agent mode
assert_contains "junie adapter has agent mode" "## Agent mode" "$(cat dist/junie/AGENTS.md)"

# Amazon Q: .amazonq/rules/lazyeng.md — plain markdown, no frontmatter required
assert_contains "amazonq adapter has agent mode" "## Agent mode" "$(cat dist/amazonq/lazyeng.md)"
case $(head -1 dist/amazonq/lazyeng.md) in
    "---") bad "amazonq adapter has no frontmatter" "Amazon Q does not use frontmatter" ;;
    *) ok "amazonq adapter has no frontmatter" ;;
esac

# Copilot modular: needs YAML frontmatter with applyTo
assert_eq "copilot-instructions starts with frontmatter" "---" "$(head -1 dist/copilot/lazyeng.instructions.md)"
assert_contains "copilot-instructions has applyTo" "applyTo:" "$(cat dist/copilot/lazyeng.instructions.md)"
assert_eq "skill starts with frontmatter" "---" "$(head -1 dist/skills/lazyeng/SKILL.md)"
assert_contains "skill name matches its directory" "name: lazyeng" "$(cat dist/skills/lazyeng/SKILL.md)"

skill_desc=$(sed -n 's/^description: //p' dist/skills/lazyeng/SKILL.md | head -1)
[ ${#skill_desc} -gt 20 ] && [ ${#skill_desc} -le 1024 ] \
    && ok "skill description is within the 1024-char spec limit" \
    || bad "skill description is within the 1024-char spec limit" "len=${#skill_desc}"

bad_eof=""
for f in $(find dist -type f); do
    [ -n "$(tail -c 1 "$f")" ] && bad_eof="$bad_eof $f"
done
assert_eq "no file ends mid-line" "" "$bad_eof"

# ── token budget ─────────────────────────────────────────────────────────────
group "token budget"
compact=$(est_tokens dist/system-prompt-compact.md)
full=$(est_tokens dist/system-prompt.md)
agents=$(est_tokens dist/AGENTS.md)
printf '       compact %s · full %s · AGENTS.md %s (est. tokens)\n' "$compact" "$full" "$agents"
[ "$compact" -le 800 ] && ok "compact prompt under 800 est. tokens" \
    || bad "compact prompt under 800 est. tokens" "$compact"
[ "$agents" -le 1200 ] && ok "always-on AGENTS.md under 1200 est. tokens" \
    || bad "always-on AGENTS.md under 1200 est. tokens" "$agents"
[ "$full" -le 1600 ] && ok "full prompt under 1600 est. tokens" \
    || bad "full prompt under 1600 est. tokens" "$full"
[ "$compact" -lt "$full" ] && ok "compact is smaller than full" || bad "compact is smaller than full"

# ── version sync ─────────────────────────────────────────────────────────────
group "version"
version=$(tr -d '[:space:]' < VERSION)
assert_contains "compress.sh version matches VERSION" "$version" "$(./compress.sh --version)"
assert_contains "install.sh version matches VERSION" "$version" "$(./install.sh --version)"
assert_contains "dist/SKILL.md carries the version" "version: \"$version\"" "$(cat dist/skills/lazyeng/SKILL.md)"
assert_contains "README carries the version" "$version" "$(cat README.md)"

# ── compress.sh behaviour ────────────────────────────────────────────────────
group "compress.sh"
assert_exit "perl syntax is valid" 0 perl -c compress.sh
assert_exit "--help exits 0" 0 ./compress.sh --help
assert_exit "--version exits 0" 0 ./compress.sh --version
assert_eq "empty stdin produces no output" "" "$(printf '' | ./compress.sh)"

check_compress() { # check_compress <input> <expected>
    assert_eq "compress: $1" "$2" "$(./compress.sh "$1")"
    once=$(./compress.sh "$1")
    assert_eq "idempotent: $1" "$once" "$(./compress.sh "$once")"
}

check_compress "Please write me a function that takes a list and returns only the unique items" \
               "fn: list → only the unique items"
check_compress "Could you please write a function that takes a list of users and returns the active ones" \
               "fn: users → the active ones"
check_compress "Could you write a function that takes an array of numbers and returns the sum" \
               "fn: numbers → the sum"
check_compress "Write me a function that takes a URL and returns parsed JSON" \
               "fn: URL → parsed JSON"
check_compress "Can you create a React component that displays a list of users with their names and emails" \
               "React: users with their names and emails"
check_compress "I would like you to help me make an API endpoint that handles authentication" \
               "API endpoint: authentication"
check_compress "Hi there, can you please just quickly fix the bug in server.js?" \
               "quickly fix the bug in server.js?"
check_compress "Please create a list of files in the directory" \
               "create a list of files in the directory"
check_compress "sort an array of objects by date" \
               "sort an array of objects by date"

# Code must survive untouched — the v1 compressor rewrote comments inside fences.
fenced_in='Please fix this:

```python
def f(x):
    # just return really fast
    return x  # actually
```'
fenced_want='fix this:

```python
def f(x):
    # just return really fast
    return x  # actually
```'
assert_eq "fenced code is passed through byte-for-byte" "$fenced_want" "$(printf '%s\n' "$fenced_in" | ./compress.sh)"
fenced_without_blank_lines='Heading
```text
first
```
Tail'
assert_eq "fenced code keeps adjacent line breaks" "$fenced_without_blank_lines" \
    "$(printf '%s\n' "$fenced_without_blank_lines" | ./compress.sh)"
fenced_delimiter_with_suffix='Please preserve this example:

```text
```not-a-close
Please keep this text
```'
fenced_delimiter_with_suffix_want='preserve this example:

```text
```not-a-close
Please keep this text
```'
assert_eq "fence-like code lines with suffixes do not close the fence" \
    "$fenced_delimiter_with_suffix_want" \
    "$(printf '%s\n' "$fenced_delimiter_with_suffix" | ./compress.sh)"
invalid_backtick_fence='Please summarize this example:
```invalid`info

Please keep compressing this prose

Please keep compressing this prose'
invalid_backtick_fence_want='summarize this example:
```invalid`info

keep compressing this prose'
assert_eq "backticks in a fence info string do not start a code fence" \
    "$invalid_backtick_fence_want" \
    "$(printf '%s\n' "$invalid_backtick_fence" | ./compress.sh)"

indented_fence='Heading
    ```text
Please just compress this prose'
assert_eq "four-space-indented fence markers do not start a fenced block" \
    'Heading
    ```text
compress this prose' \
    "$(printf '%s\n' "$indented_fence" | ./compress.sh)"
overindented_close='```text
Please just preserve this code

    ```
Please just preserve this trailing code'
assert_eq "four-space-indented fence markers do not close a fenced block" \
    "$overindented_close" \
    "$(printf '%s\n' "$overindented_close" | ./compress.sh)"

duplicate_fenced='```text
first
```

```text
first
```'
assert_eq "duplicate fenced code blocks are preserved" "$duplicate_fenced" \
    "$(printf '%s\n' "$duplicate_fenced" | ./compress.sh)"
assert_eq "preserving duplicate fenced code blocks is idempotent" "$duplicate_fenced" \
    "$(printf '%s\n' "$duplicate_fenced" | ./compress.sh | ./compress.sh)"

inline='Check the `just_really` and `actually_fine` variables please'
assert_eq "inline code is protected" \
    "Check the \`just_really\` and \`actually_fine\` variables" \
    "$(./compress.sh "$inline")"

bullets='- please just do the thing
- actually do the other thing'
assert_eq "markdown bullets keep their markers and line breaks" \
    "- do the thing
- do the other thing" \
    "$(printf '%s\n' "$bullets" | ./compress.sh)"

# --tokens flag prints estimate to stderr, stdout unchanged
tokens_out=$(./compress.sh --tokens "Please sort the list" 2>/dev/null)
tokens_err=$(./compress.sh --tokens "Please sort the list" 2>&1 >/dev/null)
assert_eq "--tokens stdout is the compressed prompt" "sort the list" "$tokens_out"
assert_contains "--tokens stderr has token estimate" "~tokens:" "$tokens_err"

# --file flag edits a file in place
FILE_TMP=$(mktemp)
printf 'Please just do the thing.\n' > "$FILE_TMP"
./compress.sh --file "$FILE_TMP"
assert_eq "--file rewrites the file" "do the thing." "$(cat "$FILE_TMP")"
rm -f "$FILE_TMP"
assert_exit "--file requires a filename" 2 ./compress.sh --file

# duplicate consecutive paragraphs are collapsed
dup_in='Fix the bug.

Fix the bug.

Add a test.'
dup_want='Fix the bug.

Add a test.'
assert_eq "duplicate paragraphs are collapsed" "$dup_want" "$(printf '%s\n' "$dup_in" | ./compress.sh)"

nonconsecutive_dup='Fix the bug.

Add a test.

Fix the bug.'
assert_eq "non-consecutive duplicate paragraphs are preserved" "$nonconsecutive_dup" \
    "$(printf '%s\n' "$nonconsecutive_dup" | ./compress.sh)"

# new filler words: literally, go ahead and, as you know
assert_eq "filler: literally" \
    "fix this" \
    "$(./compress.sh "literally fix this")"
assert_eq "filler: go ahead and (leading)" \
    "fix this" \
    "$(./compress.sh "go ahead and fix this")"
assert_eq "filler: as you know" \
    "the sky is blue." \
    "$(./compress.sh "as you know, the sky is blue.")"
assert_eq "filler: wondering if you could" \
    "fn: list → unique items" \
    "$(./compress.sh "I was wondering if you could write a function that takes a list and returns unique items")"
assert_eq "filler: working on a project where" \
    "sort this array by date" \
    "$(./compress.sh "I'm working on a project where I need to sort this array by date")"

# clipboard flag is accepted
assert_contains "help documents clipboard" "--clipboard" "$(./compress.sh --help)"

# clipboard write failures are reported even when the command starts successfully
CLIP_TMP="$TMP/clip-bin"
mkdir -p "$CLIP_TMP"
cat > "$CLIP_TMP/clipboard-stub" <<'EOF'
#!/bin/sh
case "${0##*/}" in
    pbpaste)
        [ "${FAIL_CLIPBOARD_READ:-}" = 1 ] && exit 9
        printf 'Please sort this array\n'
        ;;
    pbcopy)
        [ -z "${CLIP_WRITE_MARKER:-}" ] || : > "$CLIP_WRITE_MARKER"
        cat >/dev/null
        exit 7
        ;;
    xclip)
        if [ "$1" = "-o" ]; then
            [ "${FAIL_CLIPBOARD_READ:-}" = 1 ] && exit 9
            printf 'Please sort this array\n'
        else
            [ -z "${CLIP_WRITE_MARKER:-}" ] || : > "$CLIP_WRITE_MARKER"
            cat >/dev/null
            exit 7
        fi
        ;;
esac
EOF
chmod +x "$CLIP_TMP/clipboard-stub"
for cmd in pbpaste pbcopy xclip; do
    ln -s "$CLIP_TMP/clipboard-stub" "$CLIP_TMP/$cmd"
done
clip_err="$TMP/clipboard-stderr"
clip_write_rc=0
clip_out=$(PATH="$CLIP_TMP:/usr/bin:/bin" WAYLAND_DISPLAY= ./compress.sh --clipboard 2>"$clip_err") || clip_write_rc=$?
assert_eq "clipboard write failure exits non-zero" "1" "$clip_write_rc"
assert_eq "clipboard write failure preserves compressed output" "sort this array" "$clip_out"
assert_contains "clipboard write failure is reported" "could not copy to clipboard" "$(cat "$clip_err")"

# clipboard read failures are reported without attempting a write
clip_read_rc=0
clip_write_marker="$TMP/clipboard-write-marker"
PATH="$CLIP_TMP:/usr/bin:/bin" WAYLAND_DISPLAY= FAIL_CLIPBOARD_READ=1 \
    CLIP_WRITE_MARKER="$clip_write_marker" \
    ./compress.sh --clipboard >"$TMP/clipboard-read-out" 2>"$clip_err" || clip_read_rc=$?
assert_eq "clipboard read failure exits non-zero" "1" "$clip_read_rc"
assert_contains "clipboard read failure is reported" "failed to read from clipboard" "$(cat "$clip_err")"
assert_eq "clipboard read failure skips write" "" "$(cat "$TMP/clipboard-read-out")"
[ ! -e "$clip_write_marker" ] \
    && ok "clipboard read failure does not call the writer" \
    || bad "clipboard read failure does not call the writer"

# ── install.sh behaviour ─────────────────────────────────────────────────────
group "install.sh"
assert_exit "--list exits 0" 0 ./install.sh --list
assert_exit "unknown target is rejected" 2 ./install.sh --target nonsense --dir "$TMP"
assert_exit "corrupt scope is rejected" 2 ./install.sh --target agents --scope sideways --dir "$TMP"

P="$TMP/proj"
mkdir -p "$P"
printf '# House rules\n\nKeep my instructions.\n' > "$P/AGENTS.md"

assert_exit "install into an existing AGENTS.md" 0 ./install.sh --target agents --dir "$P"
assert_contains "block markers are present" "lazyeng:begin" "$(cat "$P/AGENTS.md")"
assert_contains "existing content survived" "Keep my instructions." "$(cat "$P/AGENTS.md")"
assert_eq "block appears exactly once" "1" "$(grep -c 'lazyeng:begin' "$P/AGENTS.md")"

sum1=$(cksum "$P/AGENTS.md")
./install.sh --target agents --dir "$P" >/dev/null
assert_eq "re-install is a no-op" "$sum1" "$(cksum "$P/AGENTS.md")"

# A second target must not disturb the first.
./install.sh --target claude --dir "$P" >/dev/null
assert_eq "AGENTS.md untouched by a CLAUDE.md install" "1" "$(grep -c 'lazyeng:begin' "$P/AGENTS.md")"
[ -f "$P/CLAUDE.md" ] && ok "CLAUDE.md created" || bad "CLAUDE.md created"

# dry-run writes nothing
D="$TMP/dry"
mkdir -p "$D"
./install.sh --target all --dir "$D" --dry-run >/dev/null
assert_eq "dry-run writes nothing" "" "$(find "$D" -type f)"

# owned files are protected unless --force
mkdir -p "$P/.cursor/rules"
printf 'mine\n' > "$P/.cursor/rules/lazyeng.mdc"
assert_exit "refuses to overwrite a file it does not own" 1 ./install.sh --target cursor --dir "$P"
assert_eq "the foreign file is intact" "mine" "$(cat "$P/.cursor/rules/lazyeng.mdc")"
assert_exit "--force overwrites it" 0 ./install.sh --target cursor --dir "$P" --force

# uninstall restores the original file exactly
assert_exit "uninstall succeeds" 0 ./install.sh --target agents --dir "$P" --uninstall
assert_eq "uninstall restores the original file" \
    "# House rules

Keep my instructions." "$(cat "$P/AGENTS.md")"
assert_eq "no markers left behind" "0" "$(grep -c 'lazyeng:begin' "$P/AGENTS.md")"

assert_exit "uninstalling an owned target" 0 ./install.sh --target cursor --dir "$P" --uninstall
[ -f "$P/.cursor/rules/lazyeng.mdc" ] && bad "owned file removed on uninstall" || ok "owned file removed on uninstall"

# new owned targets: junie and amazonq
assert_exit "junie installs" 0 ./install.sh --target junie --dir "$P"
[ -f "$P/.junie/AGENTS.md" ] && ok "junie file created" || bad "junie file created"
assert_exit "junie uninstall removes file" 0 ./install.sh --target junie --dir "$P" --uninstall
[ -f "$P/.junie/AGENTS.md" ] && bad "junie file removed on uninstall" || ok "junie file removed on uninstall"

assert_exit "amazonq installs" 0 ./install.sh --target amazonq --dir "$P"
[ -f "$P/.amazonq/rules/lazyeng.md" ] && ok "amazonq file created" || bad "amazonq file created"
assert_exit "amazonq uninstall removes file" 0 ./install.sh --target amazonq --dir "$P" --uninstall
[ -f "$P/.amazonq/rules/lazyeng.md" ] && bad "amazonq file removed on uninstall" || ok "amazonq file removed on uninstall"

assert_exit "copilot-instructions installs" 0 ./install.sh --target copilot-instructions --dir "$P"
[ -f "$P/.github/instructions/lazyeng.instructions.md" ] && ok "copilot-instructions file created" || bad "copilot-instructions file created"

# root <HARNESS>.md installs (shared mode with markers)
assert_exit "cursor-md installs" 0 ./install.sh --target cursor-md --dir "$P"
[ -f "$P/CURSOR.md" ] && ok "CURSOR.md created" || bad "CURSOR.md created"
assert_contains "CURSOR.md has markers" "lazyeng:begin" "$(cat "$P/CURSOR.md")"
assert_exit "cursor-md uninstall removes clean file" 0 ./install.sh --target cursor-md --dir "$P" --uninstall
[ -f "$P/CURSOR.md" ] && bad "CURSOR.md removed on uninstall" || ok "CURSOR.md removed on uninstall"

# --status tests
assert_exit "--status exits 0" 0 ./install.sh --status --dir "$P"
status_out=$(./install.sh --status --dir "$P")
assert_contains "--status lists targets" "agents" "$status_out"
assert_contains "--status reports not installed" "not installed" "$status_out"

# clean file that LazyEng created is deleted, not left empty
Q="$TMP/created"
mkdir -p "$Q"
./install.sh --target gemini --dir "$Q" >/dev/null
./install.sh --target gemini --dir "$Q" --uninstall >/dev/null
[ -f "$Q/GEMINI.md" ] && bad "file created by LazyEng is removed on uninstall" || ok "file created by LazyEng is removed on uninstall"

# ── docs ─────────────────────────────────────────────────────────────────────
group "docs"
for f in README.md LICENSE CHANGELOG.md CONTRIBUTING.md AGENTS.md; do
    [ -s "$f" ] && ok "$f exists" || bad "$f exists"
done
assert_contains "LICENSE is MIT" "MIT License" "$(cat LICENSE)"

missing_docs=""
for f in AGENTS.md CLAUDE.md GEMINI.md .github/copilot-instructions.md CONVENTIONS.md \
         .cursor/rules/lazyeng.mdc .windsurf/rules/lazyeng.md .clinerules/lazyeng.md \
         .claude/skills/lazyeng/SKILL.md \
         .junie/AGENTS.md .amazonq/rules/lazyeng.md \
         .github/instructions/lazyeng.instructions.md \
         CURSOR.md WINDSURF.md COPILOT.md CLINE.md JUNIE.md AMAZONQ.md MUSE.md OPENCODE.md; do
    grep -qF "$f" README.md || missing_docs="$missing_docs $f"
done
assert_eq "README documents every install destination" "" "$missing_docs"

# ── summary ──────────────────────────────────────────────────────────────────
printf '\n\033[1m%s passed, %s failed\033[0m\n' "$pass" "$fail"
if [ "$fail" -ne 0 ]; then
    printf 'failures:%b\n\n' "$failed_names"
    exit 1
fi
