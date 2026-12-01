# jj (Jujutsu) dynamic completions for Nushell.
#
# Bridges Nushell's external completer to jj's clap_complete dynamic engine.
#
# jj has no native Nushell dynamic-completion support: clap_complete's `env`
# engine only emits bash/zsh/fish/elvish/powershell (clap-rs/clap#5841 is
# unmerged). But the candidate *generation* is shell-agnostic — only the
# registration script and output framing differ per shell. So we invoke the
# engine in `fish` mode (which emits newline-delimited `value<TAB>description`)
# and reshape its output into the records Nushell's completer expects. This
# reuses every jj completer for free: bookmarks, revisions, remotes,
# operations, files, aliases, config keys.
#
# Requires Nushell 0.116+ (named completer inputs and the completion envelope).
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
# To coexist with another external completer, pass it as a fallback — jj
# handles `jj ...` lines, everything else delegates. The fallback receives the
# completer input as one record, `{token, place, buffer}`:
#
#   $env.config.completions.external.completer = (
#     jj-external-completer --fallback {|input| my-completer $input.place.command }
#   )

# Produce completion candidates for a jj command line by driving jj's
# clap dynamic engine. `words` is the full token list of the command being
# completed, e.g. [jj bookmark delete ""] — Nushell's `$place.command`. The
# trailing token is the partial word under the cursor ("" on an empty slot).
# Candidates are returned in jj's order.
export def jj-complete [words: list<string>]: nothing -> list<record> {
  # The first token is the command as typed (`jj`, or a path to it); use it as
  # both the executable and argv[0] of the completion payload so clap sees a
  # consistent invocation.
  let cmd = ($words | first)
  # clap_complete::env needs the 0-based index of the token under the cursor,
  # which is always the last word.
  let index = (($words | length) - 1 | into string)

  let result = (
    with-env { COMPLETE: "fish", _CLAP_COMPLETE_INDEX: $index } {
      # `--` tells clap_complete the rest is the line to complete; words are
      # passed as distinct argv entries, so spaces/quotes need no escaping.
      run-external $cmd "--" ...$words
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
# Lines whose command resolves to `jj` are completed via jj-complete, keeping
# jj's ordering and styling flags with `--flag-style`; any other command
# delegates to `--fallback` with the input record `{token, place, buffer}`,
# else returns null (letting Nushell apply its built-in completion).
export def jj-external-completer [
  --fallback: closure               # completer for non-jj lines; receives {token, place, buffer}
  --flag-style: any = "dark_gray"   # style for flag candidates: a colour name or {fg, bg, attr}
]: nothing -> closure {
  # Nushell binds completer inputs by parameter name, so these names matter.
  {|token, place, buffer|
    let words = $place.command
    let cmd = ($words | first | path basename | str replace -r '\.exe$' '')
    if $cmd == "jj" {
      {
        # jj already prefix-filters and ranks candidates; keep both as-is.
        options: { sort: false, filter: false }
        completions: (
          jj-complete $words
          | each {|c| if ($c.value | str starts-with "-") { $c | insert style $flag_style } else { $c } }
        )
      }
    } else if $fallback != null {
      do $fallback { token: $token, place: $place, buffer: $buffer }
    } else {
      null
    }
  }
}
