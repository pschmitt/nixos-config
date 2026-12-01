#!/usr/bin/env bash

# Wait for every GitHub Actions run (or GitLab pipeline) of one commit to finish.
# Exit codes: 0 all runs succeeded, 1 a run failed, 2 usage, 3 timeout,
# 4 no runs were ever registered for the commit, 5 runs were cancelled and none
# failed (a newer commit replaced them, or someone cancelled them), 6 the forge
# could not be queried.

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] [COMMIT]

Poll the GitHub Actions runs or GitLab pipelines of COMMIT (default: HEAD of
the current repo) until all have finished, and print one summary line. Start it once per push,
as a background command, and do other work or end your turn while it runs.

Options:
  --follow           Follow the remote head of the current branch: when a new
                     commit is pushed, switch to it instead of reporting on
                     the old one
  --timeout SECONDS  Give up after this long (default: 1800)
  --grace SECONDS    Wait this long for runs to be registered before exiting
                     with 4, or for a failing forge API to recover before
                     exiting with 6 (default: 120)
  --mr-grace SECONDS GitLab: while an open merge request has the commit as its
                     head, wait this long for its merged results pipeline
                     before exiting with 4 (default: 600)
  --branch NAME      Branch that --follow watches (default: the current
                     branch; needed in a detached checkout)
  --forge NAME       github or gitlab (default: github for a github.com
                     origin, gitlab otherwise; required outside a checkout)
  --repo OWNER/REPO  Repository (default: the current one)
  -h, --help         Show this help
EOF
}

remote_head() {
  local branch="${follow_branch:-}"
  [[ -n "$branch" ]] || branch="$(git rev-parse --abbrev-ref HEAD)" || return 1
  # A detached checkout has no branch to follow.
  [[ "$branch" != HEAD ]] || return 1
  git ls-remote origin "refs/heads/${branch}" | cut -f1
}

detect_forge() {
  local url
  if ! url="$(git remote get-url origin 2>/dev/null)"
  then
    printf 'Cannot detect the forge without an origin remote: pass --forge\n' >&2
    return 1
  fi

  case "$url" in
    *github.com*) echo github ;;
    *) echo gitlab ;;
  esac
}

# Print the runs of $1 (sha) as JSON: [{name,status,conclusion,databaseId}],
# status being "completed" or not, conclusion "success" when green.
fetch_runs() {
  local sha="$1" project
  if [[ "$forge" == github ]]
  then
    local -a gh_args=(run list --commit "$sha" --json "name,status,conclusion,databaseId")
    [[ -n "$repo" ]] && gh_args+=(--repo "$repo")
    gh "${gh_args[@]}"
    return
  fi

  project="$(gitlab_project)"
  local pipelines
  pipelines="$(glab api "projects/${project}/pipelines?sha=${sha}&per_page=100")" || return 1
  if [[ "$(jq 'length' <<< "$pipelines")" -eq 0 ]]
  then
    pipelines="$(gitlab_merge_request_pipelines "$project" "$sha")" || return 1
  fi
  jq '
    map({
      name: "pipeline \(.ref)",
      status: (if (.status | IN("success", "failed", "canceled", "skipped", "manual")) then "completed" else .status end),
      conclusion: .status,
      databaseId: .id
    })' <<< "$pipelines"
}

gitlab_project() {
  if [[ -n "$repo" ]]
  then
    jq -rn --arg r "$repo" '$r | @uri'
  else
    echo ":fullpath"
  fi
}

# Print the iids of the open merge requests of $1 (project) whose head is $2
# (sha). GitLab links a commit to its merge requests asynchronously, minutes
# after a push to a large merge request, so fall back to the recently updated
# open merge requests: a push updates the merge request at once.
gitlab_open_merge_requests() {
  local project="$1" sha="$2" filter
  # shellcheck disable=SC2016 # $sha is a jq variable
  filter='(if type == "array" then .[] else empty end) | select(.state == "opened" and .sha == $sha) | .iid'
  {
    # A commit that GitLab does not know yet (404) has no merge request either.
    glab api "projects/${project}/repository/commits/${sha}/merge_requests" 2> /dev/null | jq -r --arg sha "$sha" "$filter"
    glab api "projects/${project}/merge_requests?state=opened&order_by=updated_at&per_page=20" 2> /dev/null | jq -r --arg sha "$sha" "$filter"
  } | sort -u
}

# A push to a branch with an open merge request may start no pipeline for the
# commit itself: with merged results pipelines or merge trains, GitLab runs the
# pipeline on a merge commit. Print the pipelines of the open merge requests of
# $2 (sha) whose commit is $2 or a merge commit with $2 as a parent.
gitlab_merge_request_pipelines() {
  local project="$1" sha="$2" iid pipeline pipeline_sha
  local -a found=()

  for iid in $(gitlab_open_merge_requests "$project" "$sha")
  do
    while read -r pipeline
    do
      pipeline_sha="$(jq -r '.sha' <<< "$pipeline")"
      if [[ "$pipeline_sha" == "$sha" ]] ||
        glab api "projects/${project}/repository/commits/${pipeline_sha}" |
          jq -e --arg sha "$sha" '.parent_ids | index($sha)' > /dev/null
      then
        found+=("$pipeline")
      fi
    done < <(glab api "projects/${project}/merge_requests/${iid}/pipelines?per_page=5" | jq -c '.[]')
  done

  if [[ "${#found[@]}" -eq 0 ]]
  then
    echo '[]'
    return 0
  fi
  printf '%s\n' "${found[@]}" | jq -s '.'
}

# Drop a cancelled run when the same workflow has another run on this commit: it
# was replaced, so only the other run counts.
drop_replaced() {
  jq '
    def cancelled: .conclusion == "cancelled" or .conclusion == "canceled";
    group_by(.name)
    | map(if any(.[]; cancelled | not) then map(select(cancelled | not)) else . end)
    | add // []'
}

main() {
  local timeout=1800 grace=120 mr_grace=600 follow=0 repo="" sha="" forge=""
  follow_branch=""

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      --follow)
        follow=1
        shift
        ;;
      --timeout)
        timeout="$2"
        shift 2
        ;;
      --grace)
        grace="$2"
        shift 2
        ;;
      --mr-grace)
        mr_grace="$2"
        shift 2
        ;;
      --branch)
        follow_branch="$2"
        shift 2
        ;;
      --forge)
        forge="$2"
        shift 2
        ;;
      --repo)
        repo="$2"
        shift 2
        ;;
      *)
        sha="$1"
        shift
        ;;
    esac
  done

  sha="${sha:-$(git rev-parse HEAD)}" || return 2
  forge="${forge:-$(detect_forge)}" || return 2

  local start last_ok now runs total pending failed cancelled head mr_wait=0
  start="$(date +%s)"
  last_ok="$start"

  if [[ "$follow" -eq 1 && -z "$follow_branch" && "$(git rev-parse --abbrev-ref HEAD 2> /dev/null)" == HEAD ]]
  then
    printf 'Detached checkout: --follow cannot see new pushes without --branch\n' >&2
  fi

  while true
  do
    if [[ "$follow" -eq 1 ]]
    then
      head="$(remote_head)"
      if [[ -n "$head" && "$head" != "$sha" ]]
      then
        printf 'Remote head moved to %s, following\n' "${head:0:9}" >&2
        sha="$head"
        start="$(date +%s)"
      fi
    fi

    # An API error says nothing about the runs: never read it as "no runs".
    if ! runs="$(fetch_runs "$sha" | drop_replaced)" || [[ -z "$runs" ]]
    then
      now="$(date +%s)"
      if (( now - last_ok > grace ))
      then
        printf 'Cannot query %s for %s: API errors for %ss, CI state unknown\n' "$forge" "${sha:0:9}" "$grace" >&2
        return 6
      fi
      sleep 20
      continue
    fi
    last_ok="$(date +%s)"

    total="$(jq 'length' <<< "$runs")"
    pending="$(jq '[.[] | select(.status != "completed")] | length' <<< "$runs")"
    failed="$(jq '[.[] | select(.status == "completed" and (.conclusion | IN("success", "skipped", "cancelled", "canceled") | not))] | length' <<< "$runs")"
    cancelled="$(jq '[.[] | select(.conclusion == "cancelled" or .conclusion == "canceled")] | length' <<< "$runs")"

    if [[ "$failed" -gt 0 ]]
    then
      printf 'FAILED %s of %s runs of %s\n' "$failed" "$total" "${sha:0:9}" >&2
      jq -r '.[] | select(.status == "completed" and (.conclusion | IN("success", "skipped", "cancelled", "canceled") | not)) | "  \(.name): \(.conclusion) (run \(.databaseId))"' <<< "$runs" >&2
      if [[ "$forge" == github ]]
      then
        printf 'Inspect with: gh run view RUN_ID --log-failed | tail -n 40\n' >&2
      else
        printf 'Inspect with: glab ci trace PIPELINE_JOB | tail -n 40 (glab ci view PIPELINE_ID lists jobs)\n' >&2
      fi
      return 1
    fi
    if [[ "$cancelled" -gt 0 ]]
    then
      head=""
      [[ -z "$repo" ]] && head="$(remote_head)"
      if [[ -n "$head" && "$head" != "$sha" ]]
      then
        if [[ "$follow" -eq 1 ]]
        then
          continue
        fi
        printf 'SUPERSEDED %s of %s runs of %s cancelled, none failed; branch head is now %s\n' "$cancelled" "$total" "${sha:0:9}" "${head:0:9}" >&2
        return 5
      fi
      if [[ "$pending" -eq 0 ]]
      then
        printf 'CANCELLED %s of %s runs of %s, none failed, no newer commit on the branch\n' "$cancelled" "$total" "${sha:0:9}" >&2
        return 5
      fi
    fi
    if [[ "$total" -gt 0 && "$pending" -eq 0 ]]
    then
      printf 'All %s runs of %s succeeded\n' "$total" "${sha:0:9}"
      return 0
    fi

    now="$(date +%s)"
    if [[ "$total" -eq 0 ]] && (( now - start > grace ))
    then
      # GitLab creates a merged results pipeline only after its mergeability
      # check, which can take minutes. Keep waiting while a merge request has
      # this commit as its head.
      if [[ "$forge" == gitlab ]] && (( now - start <= mr_grace )) &&
        [[ -n "$(gitlab_open_merge_requests "$(gitlab_project)" "$sha")" ]]
      then
        if [[ "$mr_wait" -eq 0 ]]
        then
          printf 'No pipeline for %s yet; an open merge request has it as head, waiting up to %ss\n' "${sha:0:9}" "$mr_grace" >&2
          mr_wait=1
        fi
        sleep 20
        continue
      fi
      printf 'No runs registered for %s after %ss (no workflow for this push?)\n' "${sha:0:9}" "$grace" >&2
      return 4
    fi
    if (( now - start > timeout ))
    then
      printf 'Timeout: %s runs, %s pending for %s\n' "$total" "$pending" "${sha:0:9}" >&2
      return 3
    fi
    sleep 20
  done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  set -o pipefail
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
