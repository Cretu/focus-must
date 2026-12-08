#!/usr/bin/env bash
# Requests marketplace verification for the current HEAD of this plugin repository.
#
# The Omarchy plugin marketplace never promotes a new commit on its own. A
# "Verify and publish a newer upstream commit" issue must be opened for the
# exact HEAD; the bot then runs compatibility validation plus the automated
# security baseline, and a marketplace maintainer applies `approved-and-verified`.
# Until that happens the listing shows "Update unverified".
#
# Usage:
#   scripts/request-marketplace-verification.sh            # create the request
#   scripts/request-marketplace-verification.sh --dry-run  # print what would be sent
#
# Environment:
#   GH_TOKEN            required in CI; must be able to open issues on MARKETPLACE_REPO
#   PLUGIN_REPO         default: Cretu/omarchy-focus-must
#   MARKETPLACE_REPO    default: omacom/omarchy-plugin-marketplace
#   PLUGIN_ID           default: io.github.cretu.focus-must
#   PLUGIN_TITLE        default: Focus Must
#   BRANCH              default: main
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
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

command -v gh >/dev/null 2>&1 || { echo "gh is required" >&2; exit 1; }
if ! gh auth status >/dev/null 2>&1; then
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
    echo "gh is not authenticated: set the MARKETPLACE_TOKEN secret (a token with issues:write on $MARKETPLACE_REPO)." >&2
  else
    echo "gh is not authenticated (run: gh auth login)" >&2
  fi
  exit 1
fi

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

# Collect open verification requests for this plugin, split into same-SHA and stale ones.
open_requests="$(gh issue list --repo "$MARKETPLACE_REPO" --state open --limit 100 \
  --json number,title,body \
  | python3 -c '
import json, sys
sha, title = sys.argv[1], sys.argv[2]
same, stale = [], []
for issue in json.load(sys.stdin):
    if issue["title"].strip() != title:
        continue
    (same if sha in (issue["body"] or "") else stale).append(issue["number"])
print(" ".join(str(n) for n in same))
print(" ".join(str(n) for n in stale))
' "$sha" "$title")"
same_sha="${open_requests%%$'\n'*}"
stale_sha="${open_requests##*$'\n'}"

if [[ -n $same_sha ]]; then
  echo "An open verification request already covers $sha:"
  for n in $same_sha; do echo "  https://github.com/$MARKETPLACE_REPO/issues/$n"; done
  exit 0
fi

if (( dry_run )); then
  echo "--- would create in $MARKETPLACE_REPO ---"
  echo "title: $title"
  echo
  printf '%s\n' "$body"
  [[ -n $stale_sha ]] && echo "--- would mark superseded: $stale_sha ---"
  exit 0
fi

url="$(gh issue create --repo "$MARKETPLACE_REPO" --title "$title" --body "$body")"
echo "Created: $url"
if [[ -n $stale_sha ]]; then
  for n in $stale_sha; do
    gh issue comment "$n" --repo "$MARKETPLACE_REPO" \
      --body "Superseded by \`$sha\` — new verification request: $url" >/dev/null && \
      echo "Marked #$n as superseded."
  done
fi

{
  echo "Requested marketplace verification for \`$sha\`."
  echo
  echo "- Request: $url"
  echo "- The bot posts update validation and the automated security baseline for that commit."
  echo "- A marketplace maintainer applies \`approved-and-verified\` after reviewing those reports."
  echo "- Publication then replaces the verified snapshot; older snapshots stay in the registry history."
  echo
  echo "Do not edit the issue title or body after creation: the workflow binds both."
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
