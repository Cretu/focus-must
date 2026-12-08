#!/usr/bin/env bash
# Requests marketplace verification for the current HEAD of the Omarchy plugin repo.
#
# The Omarchy plugin marketplace never promotes a new commit on its own: a
# "Verify and publish a newer upstream commit" issue must be opened for the
# exact HEAD, the bot then runs compatibility validation plus the automated
# security baseline, and a maintainer applies `approved-and-verified`.
# Until then the listing shows "Update unverified".
#
# Usage:
#   scripts/request-marketplace-verification.sh              # create the issue
#   scripts/request-marketplace-verification.sh --dry-run    # print what would be sent
#
# Requires an authenticated `gh` (gh auth status) with permission to open
# issues on the marketplace repository.
set -euo pipefail

MARKETPLACE_REPO="${MARKETPLACE_REPO:-omacom/omarchy-plugin-marketplace}"
PLUGIN_REPO="${PLUGIN_REPO:-Cretu/omarchy-focus-must}"
PLUGIN_ID="${PLUGIN_ID:-io.github.cretu.focus-must}"
PLUGIN_TITLE="${PLUGIN_TITLE:-Focus Must}"
BRANCH="${BRANCH:-main}"

dry_run=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

command -v gh >/dev/null 2>&1 || { echo "gh is required" >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "gh is not authenticated (run: gh auth login)" >&2; exit 1; }

sha="$(gh api "repos/$PLUGIN_REPO/commits/$BRANCH" --jq .sha)"
if [[ ! $sha =~ ^[a-f0-9]{40}$ ]]; then
  echo "unexpected commit sha for $PLUGIN_REPO@$BRANCH: $sha" >&2
  exit 1
fi

title="[Verify]: $PLUGIN_TITLE"
body="$(cat <<EOF
### Verification action

Verify and publish a newer upstream commit

### Plugin ID

$PLUGIN_ID

### Repository URL

https://github.com/$PLUGIN_REPO

### Target commit

$sha

### Verification acknowledgment

- [x] I understand that only the exact target commit can become a verified marketplace snapshot and that verification is not a security audit.

### Standard installation acknowledgment

- [ ] I confirm that this listed root plugin supports the standard Omarchy installation path and does not require manual setup.
EOF
)"

# Skip when the marketplace already lists this exact commit as the verified snapshot.
listed_sha="$(gh api "repos/$MARKETPLACE_REPO/contents/registry.json" -H "Accept: application/vnd.github.raw" \
  | python3 -c '
import json, sys
target = sys.argv[1].lower().rstrip("/")
for source in json.load(sys.stdin).get("sources", []):
    if str(source.get("repo", "")).lower().rstrip("/") == target:
        print(source.get("listingValidatedCommit", ""))
        break
' "https://github.com/$PLUGIN_REPO")"

if [[ $listed_sha == "$sha" ]]; then
  echo "The marketplace already lists $sha as the verified snapshot; nothing to request."
  exit 0
fi

# Do not open a second request for a commit that already has one.
existing="$(gh issue list --repo "$MARKETPLACE_REPO" --state open --limit 100 \
  --json number,title,body \
  | python3 -c '
import json, sys
sha = sys.argv[1]
for issue in json.load(sys.stdin):
    if issue["title"].startswith("[Verify]:") and sha in (issue["body"] or ""):
        print(issue["number"])
        break
' "$sha")"

if [[ -n $existing ]]; then
  echo "An open verification request already covers $sha:"
  echo "  https://github.com/$MARKETPLACE_REPO/issues/$existing"
  exit 0
fi

if (( dry_run )); then
  echo "--- would create in $MARKETPLACE_REPO ---"
  echo "title: $title"
  echo
  printf '%s\n' "$body"
  exit 0
fi

url="$(gh issue create --repo "$MARKETPLACE_REPO" --title "$title" --body "$body")"
echo "Created: $url"
echo
echo "Next:"
echo "  1. The bot posts update validation and the automated security baseline for $sha."
echo "  2. A marketplace maintainer applies approved-and-verified after reviewing those reports."
echo "  3. Publication then replaces the verified snapshot; older snapshots stay in the registry history."
echo "Do not edit the issue title or body after creation: the workflow binds both."
