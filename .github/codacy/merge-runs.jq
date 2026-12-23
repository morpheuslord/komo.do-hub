# Merges the runs of one Codacy CLI SARIF file into a single run, as GitHub code scanning takes
# one run per category. Used by .github/workflows/codacy.yml:
#   jq --arg ws "$GITHUB_WORKSPACE" -f .github/codacy/merge-runs.jq results.sarif
#
# A result can point into its own run's tables: artifactLocation.index into run.artifacts,
# uriBaseId into run.originalUriBaseIds and ruleIndex into run.tool.driver.rules. Those tables
# differ between runs, so each reference is resolved against the run the result came from
# before the runs are joined: every location becomes a plain uri (relative to the checkout
# where it can be), every result names its rule by ruleId, and no index or table is kept.
# Rules are merged by id.

# The uri a uriBaseId stands for in this run, following bases that are themselves relative
# to another base; null when the run doesn't define it.
def base_uri($bases; $id; $depth):
  ($bases[$id] // null) as $b
  | if $b == null or ($b.uri // null) == null or $depth > 8 then null
    elif ($b.uriBaseId // null) != null then
      (base_uri($bases; $b.uriBaseId; $depth + 1)) as $p
      | if $p == null then null else $p + $b.uri end
    else $b.uri end
  | if . == null then null elif endswith("/") then . else . + "/" end;

# One artifactLocation as a plain uri, relative to the checkout where it can be.
def plain_location($run):
  (if (.uri // null) == null and (.index // null) != null
   then (($run.artifacts // [])[.index].location // {}) + .
   else . end)
  | del(.index)
  | if (.uri // null) != null and (.uriBaseId // null) != null
       and (.uri | test("^[A-Za-z][A-Za-z0-9+.-]*:") | not) then
      (base_uri($run.originalUriBaseIds // {}; .uriBaseId; 0)) as $p
      | if $p == null then . else .uri = $p + .uri | del(.uriBaseId) end
    else . end
  | if (.uri // null) != null then
      .uri |= (sub("^file://"; "")
               | if $ws != "" and startswith($ws + "/") then .[($ws | length) + 1:] else . end
               | if startswith("/") then "file://" + . else . end)
    else . end;

.runs as $all
| .runs = [
    ($all[0] | del(.artifacts, .originalUriBaseIds))
    | .tool.driver.rules = ([$all[].tool.driver.rules[]? | select(.id != null)] | unique_by(.id))
    | ([$all[].invocations[]?]) as $inv | (if $inv == [] then del(.invocations) else .invocations = $inv end)
    | .results = [
        $all[] as $run
        | $run.results[]?
        | (if (.ruleId // null) == null and (.ruleIndex // null) != null
           then .ruleId = (($run.tool.driver.rules // [])[.ruleIndex].id) else . end)
        | (if (.ruleId // null) == null and (.rule.index // null) != null
           then .ruleId = (($run.tool.driver.rules // [])[.rule.index].id) else . end)
        | (if (.ruleId // null) == null and (.rule.id // null) != null then .ruleId = .rule.id else . end)
        | del(.ruleIndex, .rule)
        | (.. | objects | select(has("artifactLocation")) | .artifactLocation) |= plain_location($run)
      ]
  ]
