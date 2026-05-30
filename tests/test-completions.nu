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

  # 6. dispatch: jj lines handled, others delegate to the fallback
  $count += 1
  let probe = (jj-external-completer --fallback {|spans| [{ value: $"FB:($spans | first)" }] })
  let jj_out = (do $probe [jj bookmark delete ""] | get value)
  let other = (do $probe [git status] | get value)
  if ("another-bookmark" in $jj_out) and ($other == ["FB:git"]) {
    print "ok   6  dispatch routes jj to jj-complete and others to fallback"
  } else {
    print $"FAIL 6  jj_out=($jj_out | first 3) other=($other)"; $failures += 1
  }

  # 7. no fallback configured -> null for non-jj (Nushell uses its default)
  $count += 1
  let bare = (jj-external-completer)
  if ((do $bare [git status]) == null) {
    print "ok   7  non-jj command with no fallback yields null"
  } else {
    print "FAIL 7  expected null for non-jj without fallback"; $failures += 1
  }

cd /
rm -rf $repo

print $"\n($count - $failures)/($count) passed"
if $failures > 0 { exit 1 }
