# jj (Jujutsu) dynamic completions for Nushell.
#
# Bridges Nushell's external completer to jj's clap_complete dynamic engine.
#
# jj has no native Nushell dynamic-completion support: clap_complete's `env`
# engine only emits bash/zsh/fish/elvish/powershell, and the Nushell-native
# work (clap-rs/clap#5841) is unstabilized as of 2026-05. But the candidate
# *generation* is shell-agnostic — only the registration script and output
# framing differ per shell. So we invoke the engine in `fish` mode (which emits
# newline-delimited `value<TAB>description`) and reshape its output into the
# records Nushell's completer expects. This reuses every jj completer for free:
# bookmarks, revisions, remotes, operations, files, aliases, config keys.
#
# Setup (in config.nu):
#
#   use /path/to/jj-completions.nu *
#   $env.config.completions.external = {
#     enable: true
#     max_results: 200
#     completer: (jj-external-completer)
#   }
#
# To coexist with another external completer (e.g. carapace), pass it as a
# fallback — jj handles `jj ...` lines, everything else delegates:
#
#   let carapace = {|spans| carapace $spans.0 nushell ...$spans | from json }
#   $env.config.completions.external.completer = (
#     jj-external-completer --fallback $carapace
#   )

# Produce completion candidates for a jj command line by driving jj's
# clap dynamic engine. `spans` is the full token list of the line being
# completed, e.g. [jj bookmark delete ""]. The trailing token is the partial
# word under the cursor (Nushell supplies "" when the cursor follows a space).
export def jj-complete [spans: list<string>]: nothing -> list<record> {
  # The first token is the command as typed (`jj`, or a path/alias to it); use
  # it as both the executable and argv[0] of the completion payload so clap
  # sees a consistent invocation.
  let cmd = ($spans | first)
  # clap_complete::env needs the 0-based index of the token under the cursor.
  # Nushell appends the partial word as the last span, so that's len - 1.
  let index = (($spans | length) - 1 | into string)

  let result = (
    with-env { COMPLETE: "fish", _CLAP_COMPLETE_INDEX: $index } {
      # `--` tells clap_complete the rest is the line to complete; spans are
      # passed as distinct argv entries, so spaces/quotes need no escaping.
      run-external $cmd "--" ...$spans
    } | complete
  )

  # jj exits 0 even outside a repo (value completers degrade to empty rather
  # than erroring). A nonzero exit means the bridge itself failed — yield
  # nothing so Nushell falls back to its default (file) completion.
  if $result.exit_code != 0 { return [] }

  $result.stdout
  | lines
  | where ($it | str trim | is-not-empty)
  | each {|line|
      let cols = ($line | split row "\t")
      { value: ($cols | first), description: ($cols | get 1? | default "") }
    }
}

# Build an external-completer closure for `$env.config.completions.external`.
# Lines whose command resolves to `jj` are completed via jj-complete; any other
# command delegates to `--fallback` if given, else returns null (letting
# Nushell apply its built-in completion).
export def jj-external-completer [
  --fallback: closure  # completer to handle non-jj command lines
]: nothing -> closure {
  {|spans|
    let cmd = ($spans | first | path basename | str replace -r '\.exe$' '')
    if $cmd == "jj" {
      jj-complete $spans
    } else if $fallback != null {
      do $fallback $spans
    } else {
      null
    }
  }
}
