# Turns `dart analyze --format=machine` output into SARIF for GitHub code
# scanning, the way Codacy's own Dart Analyzer runner does, with rule ids
# and levels kept. Used by .github/workflows/codacy.yml:
#   jq -R -s --arg ws "$GITHUB_WORKSPACE" --arg version "$DART_VERSION" \
#     -f .github/codacy/dart-machine-to-sarif.jq analyze.txt
#
# Each line is SEVERITY|TYPE|CODE|FILE|LINE|COLUMN|LENGTH|MESSAGE, with any
# | inside a field written as \|.

def unescape: gsub("\\\\(?<c>[|\\\\])"; .c);

def level:
  if . == "ERROR" then "error" elif . == "WARNING" then "warning" else "note" end;

def region:
  ((if .line < 1 then 1 else .line end) as $l | (if .column < 1 then 1 else .column end) as $c
   | { startLine: $l, startColumn: $c } + (if .length > 0 then { endColumn: ($c + .length) } else {} end));

def relative:
  if $ws != "" and startswith($ws + "/") then .[($ws | length) + 1:] else . end;

[ split("\n")[]
  | select(length > 0)
  | [splits("(?<!\\\\)\\|")] | select(length >= 8)
  | { severity: .[0], type: .[1], code: (.[2] | ascii_downcase), file: (.[3] | unescape | relative),
      line: (.[4] | tonumber? // 1), column: (.[5] | tonumber? // 1), length: (.[6] | tonumber? // 0),
      message: (.[7:] | join("|") | unescape) } ] as $issues
| {
    "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
    version: "2.1.0",
    runs: [ {
      tool: { driver: {
        name: "dartanalyzer",
        informationUri: "https://dart.dev/tools/analysis",
        version: $version,
        rules: [ $issues | unique_by(.code)[]
                 | { id: .code, name: .code,
                     shortDescription: { text: "Dart analyzer: \(.code) (\(.type | ascii_downcase))" },
                     helpUri: (if .type == "LINT" then "https://dart.dev/tools/linter-rules/\(.code)" else "https://dart.dev/tools/diagnostics/\(.code)" end),
                     defaultConfiguration: { level: (.severity | level) } } ]
      } },
      results: [ $issues[]
                 | { ruleId: .code, level: (.severity | level), message: { text: .message },
                     locations: [ { physicalLocation: { artifactLocation: { uri: .file }, region: region } } ] } ]
    } ]
  }
