# Test harness for jj-completions.nu.
#
# Self-contained: builds a throwaway jj repo with known bookmarks, exercises the
# completer, and exits nonzero if any assertion fails. Run with:
#   nu tests/test-completions.nu

const MODULE = (path self | path dirname | path join .. jj-completions.nu)
use $MODULE *

# --- test scaffolding ---------------------------------------------------------

mut failures = 0
mut count = 0

def values [spans: list<string>]: nothing -> list<string> {
  jj-complete $spans | get value
}

# --- build a throwaway repo with deterministic contents -----------------------

# Pin jj config so the harness is independent of the user's environment.
$env.JJ_CONFIG = "/dev/null"

let repo = (mktemp -d | str trim)
cd $repo
^jj git init out+err> /dev/null
^jj config set --repo user.name test out+err> /dev/null
^jj config set --repo user.email test@example.com out+err> /dev/null
"hello" | save -f file.txt
^jj describe -m "seed commit" out+err> /dev/null
^jj bookmark create another-bookmark out+err> /dev/null
^jj bookmark create my-feature-bookmark out+err> /dev/null
^jj bookmark create zzz-third out+err> /dev/null

let all_bookmarks = [another-bookmark my-feature-bookmark zzz-third]

  # 1. empty trailing token -> every bookmark offered
  $count += 1
  let v = (values [jj bookmark delete ""])
  if ($all_bookmarks | all {|b| $b in $v }) {
    print "ok   1  bookmark delete <tab> lists all bookmarks"
  } else {
    print $"FAIL 1  expected all of ($all_bookmarks), got ($v)"; $failures += 1
  }

  # 2. partial token -> jj prefix-filters
  $count += 1
  let v = (values [jj bookmark forget my])
  if ("my-feature-bookmark" in $v) and ("another-bookmark" not-in $v) {
    print "ok   2  bookmark forget my<tab> filters to the prefix match"
  } else {
    print $"FAIL 2  expected only my-* , got ($v)"; $failures += 1
  }

  # 3. descriptions survive the TSV reshape
  $count += 1
  let recs = (jj-complete [jj bookmark delete ""] | where value == "my-feature-bookmark")
  if (($recs | length) == 1) and (($recs | first | get description | str trim) != "") {
    print "ok   3  candidates carry descriptions"
  } else {
    print $"FAIL 3  missing/empty description: ($recs)"; $failures += 1
  }

  # 4. revision context also resolves bookmarks (revisions completer)
  $count += 1
  let v = (values [jj new ""])
  if ("my-feature-bookmark" in $v) {
    print "ok   4  jj new <tab> completes revisions incl. bookmarks"
  } else {
    print $"FAIL 4  expected bookmark among revisions, got ($v | first 8)"; $failures += 1
  }

  # 5. flags are offered alongside values
  $count += 1
  let v = (values [jj bookmark delete ""])
  if ("--repository" in $v) {
    print "ok   5  flags included in candidates"
  } else {
    print $"FAIL 5  expected --repository among ($v)"; $failures += 1
  }

  # The remaining tests drive the closure through Nushell's real completion
  # engine (`commandline complete`), which binds completer inputs by name.

  # 6. dispatch: jj lines handled, others delegate to the fallback with the
  #    {token, place, buffer} input record
  $count += 1
  $env.config.completions.external = {
    enable: true
    completer: (jj-external-completer --fallback {|input|
      [{ value: $"FB:($input.place.command | str join ' '):($input.token.text):($input.buffer)" }]
    })
  }
  let jj_out = ("jj bookmark delete " | commandline complete)
  let other = ("git sta" | commandline complete)
  if ("another-bookmark" in $jj_out) and ($other == ["FB:git sta:sta:git sta"]) {
    print "ok   6  dispatch routes jj to jj-complete and others to fallback"
  } else {
    print $"FAIL 6  jj_out=($jj_out | first 3) other=($other)"; $failures += 1
  }

  # 7. no fallback configured -> null for non-jj, so Nushell's default (file)
  #    completion applies. `cat` is external, so the external completer runs;
  #    the path is absolute because `commandline complete` resolves relative
  #    paths against the shell's startup directory, not this script's `cd`.
  $count += 1
  let line = $"cat ($repo)/fi"
  $env.config.completions.external = { enable: false, completer: null }
  let builtin = ($line | commandline complete)
  $env.config.completions.external = { enable: true, completer: (jj-external-completer) }
  let bare = ($line | commandline complete)
  if ($bare == $builtin) and ($bare | any {|p| $p ends-with "file.txt" }) {
    print "ok   7  non-jj command with no fallback defers to Nushell's default"
  } else {
    print $"FAIL 7  expected ($builtin), got ($bare)"; $failures += 1
  }

  # 8. Nushell presents candidates in jj's order (no re-sort or re-filter)
  $count += 1
  let presented = ("jj bookmark delete " | commandline complete)
  let raw = (values [jj bookmark delete ""])
  if $presented == $raw {
    print "ok   8  presented order matches jj's order"
  } else {
    print $"FAIL 8  expected ($raw | first 5), got ($presented | first 5)"; $failures += 1
  }

  # 9. flags carry --flag-style; values are left to the theme
  $count += 1
  $env.config.completions.external = {
    enable: true
    completer: (jj-external-completer --flag-style "red")
  }
  let recs = ("jj bookmark delete " | commandline complete --detailed)
  let flag = ($recs | where value == "--repository" | first)
  let value = ($recs | where value == "another-bookmark" | first)
  if ($flag.style? == "red") and ($value.style? == null) {
    print "ok   9  flags styled, values unstyled"
  } else {
    print $"FAIL 9  flag=($flag) value=($value)"; $failures += 1
  }

  # 10. the completer uses named inputs, so Nushell emits no deprecation warning
  $count += 1
  let probe = (
    ^$nu.current-exe -n -c $"use '($MODULE)' *
      $env.config.completions.external = { enable: true, completer: \(jj-external-completer\) }
      'jj bookmark delete ' | commandline complete | ignore"
    | complete
  )
  if ($probe.exit_code == 0) and ("deprecated" not-in $probe.stderr) {
    print "ok  10  no deprecation warnings"
  } else {
    print $"FAIL 10  exit=($probe.exit_code) stderr=($probe.stderr)"; $failures += 1
  }

cd /
rm -rf $repo

print $"\n($count - $failures)/($count) passed"
if $failures > 0 { exit 1 }
