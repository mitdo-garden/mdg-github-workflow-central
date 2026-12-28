#!/usr/bin/env bash
# Opens an issue and waits until an approver comments "approve" or "deny".
# Input: PLATFORM SERVICE TARGET VERSION GH_TOKEN RUNNER_TEMP.
set -euo pipefail

wait_minutes=1 # the runner is paid for while it waits. Too late? "Re-run failed jobs" asks again
approvers="$(jq -er '.prd_approvers | join(",")' "$PLATFORM/config.json")"
[ -n "$approvers" ] || { echo "::error::config.json has no prd_approvers"; exit 1; }

deletes="$(cat "$RUNNER_TEMP/deletes.txt")"
run_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
body="Review the plan in $run_url, then comment \`approve\` or \`deny\`. Approvers: $approvers. Waits $wait_minutes minute. Too late? Choose \"Re-run failed jobs\" in the run to be asked again."
if [ -n "$deletes" ]; then body+=$'\n\n**This deletes or replaces:**\n'"$deletes"; fi

issue_url="$(gh issue create --repo "$GITHUB_REPOSITORY" --title "Approve $SERVICE $VERSION in $TARGET (run $GITHUB_RUN_NUMBER)" --body "$body")"
number="${issue_url##*/}"
echo "Waiting for approval: $issue_url"

# Developers can edit other people's comments in their repo, so edited comments do not count
answer=""
deadline=$((SECONDS + wait_minutes * 60))
while [ -z "$answer" ] && [ "$SECONDS" -lt "$deadline" ]; do
  sleep "${POLL_SECONDS:-5}"
  answer="$(gh api "repos/$GITHUB_REPOSITORY/issues/$number/comments" --paginate \
    --jq '.[] | select(.created_at == .updated_at) | [.user.login, (.body | ascii_downcase | gsub("\\s"; ""))] | @tsv' |
    awk -F'\t' -v ok=",$approvers," 'index(ok, "," $1 ",") && ($2 == "approve" || $2 == "deny") { print $2; exit }')"
done

gh issue close "$number" --repo "$GITHUB_REPOSITORY" --comment "Result: ${answer:-timed out}"
[ "$answer" = "approve" ] || { echo "::error::Not approved: ${answer:-timed out}"; exit 1; }
