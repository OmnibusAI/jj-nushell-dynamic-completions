# jj dynamic completions for Nushell

Tab-completion of live jj data — bookmarks, revisions, remotes, operations,
files, aliases, config keys — in Nushell.

## How it works

jj already ships rich *dynamic* completions, but only for shells
clap_complete's `env` engine supports (bash/zsh/fish/elvish/powershell).
`jj util completion nushell` exists but is **static** — subcommands and flags
only, no bookmark/revision completion.

The candidate *generation* inside jj is shell-agnostic, though. This module
drives jj's dynamic engine in `fish` mode (newline-delimited
`value<TAB>description`) and reshapes the output into Nushell completion
records, wiring it in as an [external
completer](https://www.nushell.sh/cookbook/external_completers.html). Every jj
completer is reused as-is, so completions track jj's own logic across versions.

Candidates keep jj's ordering (local bookmarks, change IDs, remote
bookmarks, then flags), and flags are styled apart from values.

This is a bridge, not a plugin — Nushell plugins add commands, they can't
register completers for an external binary like `jj`.

## Setup

Requires Nushell 0.116+.

Add to `config.nu` (use an **absolute path**; `use` resolves relative to the
config file, not your cwd):

```nushell
use /abs/path/to/jj-completions.nu *

$env.config.completions.external = {
  enable: true
  max_results: 200
  completer: (jj-external-completer)
}
```

### Coexisting with other completers

Nushell allows one external completer. To keep completions for other commands,
pass a fallback — jj lines are handled here, everything else delegates. The
fallback receives the completer input as one record, `{token, place, buffer}`:

```nushell
$env.config.completions.external.completer = (
  jj-external-completer --fallback {|input| my-completer $input.place.command }
)
```

To reuse an existing completer that takes named inputs (e.g. `{|place| …}`),
adapt it: `--fallback {|input| do $other $input.place }`.

## API

- `jj-complete (words: list<string>) -> list<record>` — core: takes the tokens
  of a jj command (Nushell's `$place.command`, partial word last), returns
  `{value, description}` candidates from jj's engine, in jj's order.
- `jj-external-completer [--fallback: closure] [--flag-style: any] -> closure` —
  builds the closure for `$env.config.completions.external.completer`. Routes
  `jj …` lines to `jj-complete`, unsorted and unfiltered, with flags styled by
  `--flag-style` (colour name or `{fg, bg, attr}`; default `dark_gray`).
  Delegates other lines to `--fallback` with `{token, place, buffer}`, or
  returns `null` (Nushell's default completion) when none is given.

## Tests

```nushell
nu tests/test-completions.nu
```

Builds a throwaway jj repo with known bookmarks, exercises the completer
end-to-end through Nushell's completion engine (`commandline complete`), and
exits nonzero on failure.

## Caveats

- **Unstable protocol.** Relies on clap_complete's `unstable-dynamic` env
  protocol (the `COMPLETE` / `_CLAP_COMPLETE_INDEX` contract). It could shift
  between clap majors; pin/test against jj releases.
- **One subprocess per Tab.** Latency is dominated by process spawn; jj uses
  `--ignore-working-copy` internally to stay cheap. Consider caching if it ever
  feels sluggish on large repos.
- **Styling by kind.** jj's shell output carries only value and description,
  not the candidate's kind, so only flags vs values can be styled reliably.
- **Native path.** If clap-rs/clap#5841 (native Nushell dynamic support) lands
  and jj adopts it, `jj util completion nushell` would supersede this bridge.
