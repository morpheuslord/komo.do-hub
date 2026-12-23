#!/usr/bin/env bash
# Runs a Flutter build command, trying again when Gradle can't fetch a plugin or a dependency.
#
# On a runner without a Gradle cache, Gradle downloads the Android Gradle plugin and every
# dependency fresh, and a download that fails on the way (a dropped connection, a 429 or 5xx
# from Google's Maven or the mirror) can end the build with the plugin "not found". The same
# version resolves on the next try, so this tries up to three times, 30 and then 90 seconds
# apart. The last try runs with --verbose, so the log shows each request Gradle made and the
# answer it got. A build that fails for any other reason (a compile error) fails at once.
#
# Usage: .github/scripts/gradle-retry.sh flutter build apk --debug
set -uo pipefail

log="$(mktemp)"
for attempt in 1 2 3; do
  extra=()
  if [ "$attempt" -eq 3 ]; then extra=(--verbose); fi
  "$@" "${extra[@]}" 2>&1 | tee "$log"
  status=${PIPESTATUS[0]}
  if [ "$status" -eq 0 ]; then exit 0; fi
  if ! grep -Eq "was not found in any of the following sources|Could not resolve|Could not GET|Could not HEAD|Read timed out|Connection reset|Received status code (429|5[0-9][0-9])" "$log"; then
    exit "$status"
  fi
  if [ "$attempt" -lt 3 ]; then
    wait=$(( attempt == 1 ? 30 : 90 ))
    echo "::warning::Gradle couldn't fetch a plugin or dependency (try $attempt of 3); trying again in ${wait}s"
    sleep "$wait"
  fi
done
exit "$status"
