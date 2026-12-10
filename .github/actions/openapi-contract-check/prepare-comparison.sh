#!/usr/bin/env bash
# Downloads the contracts of the commit the branch started from and pairs each
# contract of the branch with the one of the same version.
set -euo pipefail

readonly work='.oasdiff'
readonly max_previous_versions=2
readonly contract_file='^openapi(\.v[0-9]+)?\.json$'
readonly previous_version_file='^openapi\.v([0-9]+)\.json$'

mkdir -p "$work/base"
cp "$ACTION_PATH/levels.txt" "$work/levels.txt"
echo 'severity-levels: levels.txt' > "$work/config.yaml"

base_commit=$(gh api "repos/$GITHUB_REPOSITORY/compare/$DEFAULT_BRANCH...$GITHUB_SHA?per_page=1" --jq '.merge_base_commit.sha')

if files=$(gh api "repos/$GITHUB_REPOSITORY/contents/$SERVICE?ref=$base_commit" --jq '.[].name' 2> "$work/list.err"); then
  for file in $(grep -E "$contract_file" <<< "$files" || true); do
    gh api -H 'Accept: application/vnd.github.raw' \
      "repos/$GITHUB_REPOSITORY/contents/$SERVICE/$file?ref=$base_commit" > "$work/base/$file"
  done
elif ! grep -q 'Not Found (HTTP 404)' "$work/list.err"; then
  cat "$work/list.err" >&2
  exit 1
fi

major_version() {
  jq -r '.info.version | ltrimstr("v") | split(".")[0]' "$1"
}

if [[ -f "$work/base/openapi.json" ]]; then
  echo 'current=true' >> "$GITHUB_OUTPUT"
fi

slot=0
for revision in "$SERVICE"/openapi.v*.json; do
  [[ -f "$revision" && $(basename "$revision") =~ $previous_version_file ]] || continue
  version=${BASH_REMATCH[1]}
  if [[ -f "$work/base/openapi.v$version.json" ]]; then
    base="$work/base/openapi.v$version.json"
  elif [[ -f "$work/base/openapi.json" && $(major_version "$work/base/openapi.json") == "$version" ]]; then
    base="$work/base/openapi.json"
  else
    echo "::warning::$revision has no contract of version $version to compare with in the commit the branch started from"
    continue
  fi

  slot=$((slot + 1))
  if ((slot > max_previous_versions)); then
    echo "::error::$SERVICE keeps more than $max_previous_versions previous versions of its contract and this action only compares $max_previous_versions" >&2
    exit 1
  fi
  cp "$base" "$work/previous-$slot.base.json"
  cp "$revision" "$work/previous-$slot.revision.json"
  echo "previous-$slot=true" >> "$GITHUB_OUTPUT"
done

for base in "$work"/base/openapi.v*.json; do
  [[ -f "$base" ]] || continue
  if [[ ! -f "$SERVICE/$(basename "$base")" ]]; then
    echo "::warning::$SERVICE no longer keeps $(basename "$base"), which the commit the branch started from has"
  fi
done
