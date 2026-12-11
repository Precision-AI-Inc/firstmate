#!/usr/bin/env bash
# team/knowledge-hub/seed.sh - the Knowledge Hub team seed carried by the
# Precision-AI-Inc fork of firstmate (its knowledge-hub branch).
#
# Every Knowledge Hub teammate runs their own firstmate, and firstmate keeps
# project registrations and captain preferences private per home (data/, never
# in git). This script writes the team's firstmate-side settings into a home
# that does not have them yet, reusing the existing owners rather than new
# formats: the data/projects.md registry line format owned by
# bin/fm-project-mode.sh's header, the clone + no-mistakes init path of the
# project-management skill, and data/captain-shared.md (docs/configuration.md
# "Captain Preferences"; its required header is checked by
# shared_captain_header_valid in bin/fm-config-inherit-lib.sh). The workflow
# itself lives in the knowledge-hub repository's AGENTS.md, section "Agent MVP
# team workflow"; the preferences written here only point firstmate at it.
#
# Usage:
#   team/knowledge-hub/seed.sh check
#   team/knowledge-hub/seed.sh suggest
#   team/knowledge-hub/seed.sh apply --dev-branch dev-<name>
#   team/knowledge-hub/seed.sh skip
#   team/knowledge-hub/seed.sh -h | --help
#
# check    Local only, no network, never writes. bin/fm-session-start.sh runs it
#          in its CONTEXT stage. It prints one TEAM_SEED line telling firstmate
#          to confirm the person's dev-<name> branch and run apply (a session
#          without the fleet lock stays read-only as its digest says), and
#          prints nothing when the seed has
#          nothing to do: knowledge-hub is already registered in
#          data/projects.md, this is a secondmate home (.fm-secondmate-home
#          marker or data/charter.md), or the person declined with skip.
# suggest  Prints the default branch name, dev-<GitHub login>, read with
#          `gh api user --jq .login`. Firstmate shows it to the person and asks
#          them once to confirm or correct it before apply.
# apply    On a primary home with no knowledge-hub registration:
#            1. clones the repository into projects/knowledge-hub, or reuses an
#               existing clone there whose origin is that repository (any other
#               existing path is refused, never overwritten);
#            2. runs `no-mistakes init` and `no-mistakes doctor` in the clone,
#               removing a clone this run created when either fails;
#            3. appends the "## Knowledge Hub team" section to
#               data/captain-shared.md (creating the file with its required
#               main-authoritative header when absent): the standing workflow,
#               merge-commit, and explicit-branch preferences, plus dev-<name>
#               recorded as an epic integration branch for knowledge-hub
#               (AGENTS.md hard rule 2 epic-branch exception). A file that
#               already has that heading is left unchanged;
#            4. last, registers `knowledge-hub [no-mistakes]` (full pipeline, no
#               +yolo) in data/projects.md, creating the file when absent.
#          With knowledge-hub already registered it changes nothing and exits 0,
#          so running it twice is safe; a run interrupted before step 4 can be
#          rerun and finishes the remaining steps without repeating done ones.
# skip     Records the person's decision not to apply the seed in this home
#          (an empty config/team-knowledge-hub-seed-skipped), so check stays
#          silent. Remove that file to be asked again.
#
# Environment: FM_HOME, FM_DATA_OVERRIDE, FM_CONFIG_OVERRIDE, and
# FM_PROJECTS_OVERRIDE resolve the home as the bin/ scripts do.
# FM_TEAM_KH_URL overrides the clone URL (default
# https://github.com/Precision-AI-Inc/knowledge-hub.git), for a mirror or a test.
#
# Exit status: 0 on success or nothing to do, 1 on a refusal or failed step
# (named on stderr), 2 on a usage error.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
PROJECTS="${FM_PROJECTS_OVERRIDE:-$FM_HOME/projects}"
REG="$DATA/projects.md"
SHARED="$DATA/captain-shared.md"
SKIPPED="$CONFIG/team-knowledge-hub-seed-skipped"
NAME=knowledge-hub
CLONE="$PROJECTS/$NAME"
URL="${FM_TEAM_KH_URL:-https://github.com/Precision-AI-Inc/knowledge-hub.git}"
SECTION_HEADING="## Knowledge Hub team"
SELF="$FM_ROOT/team/knowledge-hub/seed.sh"

usage() {
  sed -n '/^# Usage:/,/^# Exit status/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

die() {
  printf 'team seed: %s\n' "$1" >&2
  exit 1
}

# Same whole-name rule as bin/fm-project-mode.sh: the line starts with
# "- knowledge-hub" and the name is followed by the line end, " [" or " - ".
registered() {
  [ -f "$REG" ] || return 1
  awk -v n="$NAME" '
    { prefix = "- " n; plen = length(prefix)
      if (substr($0, 1, plen) != prefix) next
      after = substr($0, plen + 1)
      if (after == "" || substr(after, 1, 2) == " [" || substr(after, 1, 3) == " - ") { found = 1; exit } }
    END { exit found ? 0 : 1 }' "$REG"
}

secondmate_home() {
  [ -f "$FM_HOME/.fm-secondmate-home" ] || [ -f "$DATA/charter.md" ]
}

valid_dev_branch() {
  case "$1" in
    dev-*) ;;
    *) return 1 ;;
  esac
  case "${1#dev-}" in
    ''|*[!A-Za-z0-9._-]*|[._-]*) return 1 ;;
  esac
  git check-ref-format --branch "$1" >/dev/null 2>&1
}

# owner/repo of a GitHub remote URL, lowercased, for an origin comparison that
# accepts https and ssh spellings with or without ".git".
repo_slug() {
  local u=$1
  u=${u%/}
  u=${u%.git}
  case "$u" in
    git@github.com:*) u=${u#git@github.com:} ;;
    ssh://git@github.com/*) u=${u#ssh://git@github.com/} ;;
    https://github.com/*) u=${u#https://github.com/} ;;
    http://github.com/*) u=${u#http://github.com/} ;;
  esac
  printf '%s\n' "$u" | tr '[:upper:]' '[:lower:]'
}

shared_header() {
  cat <<'EOF'
# Shared captain preferences

This file is main-authoritative: edited only in the primary firstmate home, read-only in secondmate homes, and must not be edited there. A secondmate that discovers a new captain preference routes it to the main firstmate through marked status or a document pointer.
EOF
}

# The one owner of the team preference text written into data/captain-shared.md.
shared_section() {
  local dev=$1 today=$2
  cat <<EOF
$SECTION_HEADING

Written once by the team seed (team/knowledge-hub/seed.sh in the Precision-AI-Inc firstmate fork) on $today; the seed never rewrites this section, so edit it here.

- knowledge-hub work follows the repository's \`AGENTS.md\` section "Agent MVP team workflow", including its subsection "Firstmate: a second mate owns each issue". Re-read that section from the current \`develop\` before starting each new issue, because the team changes it. Agent MVP work is tracked on GitHub issues on the "Agent MVP" project board of Precision-AI-Inc/knowledge-hub, not in Jira; existing Jira work stays in Jira.
- knowledge-hub branch chain: \`main\` <- \`develop\` (default) <- \`$dev\` (this captain's personal integration branch) <- issue branch \`<type>/<issue>-<short-name>\` <- task branches \`<issue branch>--<sub-issue>\`.
- knowledge-hub merges from \`$dev\` into \`develop\` and from \`develop\` into \`main\` happen only on the captain's explicit word for that PR, and always as a merge commit, never squash: \`bin/fm-pr-merge.sh <task-id> <pr-url> -- --merge\`.
- knowledge-hub issue and task work always gets an explicit branch name and starting branch, never the default \`fm/\` prefix: choose \`--branch-prefix\` and the task id so that together they spell the workflow's branch name, and pass \`--base-branch\` (\`$dev\` for an issue branch, the issue branch for a task branch) on the brief, the spawn, and any promotion.

Epic integration branches (AGENTS.md hard rule 2 epic-branch exception: a green PR whose base is one of these merges without a per-merge word; record each issue branch here when its second mate creates it, and remove it once it has merged):
- knowledge-hub: \`$dev\` (standing personal integration branch, recorded $today)
EOF
}

cmd_check() {
  [ "$#" -eq 0 ] || { usage >&2; exit 2; }
  secondmate_home && return 0
  registered && return 0
  [ -e "$SKIPPED" ] && return 0
  printf 'TEAM_SEED: this is the Knowledge Hub team fork, and knowledge-hub is not registered in this home yet, so the team settings are not applied. Ask the captain once to confirm their personal integration branch, offering the default that %q suggest prints; then run %q apply --dev-branch <their branch>. If they decline, run %q skip.\n' "$SELF" "$SELF" "$SELF"
}

cmd_suggest() {
  [ "$#" -eq 0 ] || { usage >&2; exit 2; }
  local login
  login=$(gh api user --jq .login 2>/dev/null) || die "could not read the GitHub login with 'gh api user --jq .login'; run 'gh auth login' or ask the captain for their branch name"
  [ -n "$login" ] || die "'gh api user --jq .login' printed no login; ask the captain for their branch name"
  printf 'dev-%s\n' "$login"
}

cmd_skip() {
  [ "$#" -eq 0 ] || { usage >&2; exit 2; }
  mkdir -p "$CONFIG"
  : > "$SKIPPED"
  printf 'team seed: skipped in this home; remove %s to be asked again\n' "$SKIPPED"
}

cmd_apply() {
  local dev="" today created=0 origin sep
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --dev-branch) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; dev=$2; shift 2 ;;
      --dev-branch=*) dev=${1#--dev-branch=}; shift ;;
      *) usage >&2; exit 2 ;;
    esac
  done
  [ -n "$dev" ] || { usage >&2; exit 2; }
  valid_dev_branch "$dev" || die "'$dev' is not a dev-<name> branch name (letters, digits, '.', '_' or '-' after 'dev-')"
  secondmate_home && die "this is a secondmate home; the team seed applies only to a primary home"
  if registered; then
    printf 'team seed: %s is already registered in %s; nothing changed\n' "$NAME" "$REG"
    return 0
  fi
  today=$(date +%Y-%m-%d)

  # 1. Clone, or reuse a clone of this same repository.
  if [ -e "$CLONE" ] || [ -L "$CLONE" ]; then
    if [ -L "$CLONE" ] || [ ! -d "$CLONE" ]; then
      die "$CLONE exists and is not a directory; refusing to touch it"
    fi
    origin=$(git -C "$CLONE" remote get-url origin 2>/dev/null) || die "$CLONE exists but is not a git clone with an origin remote; refusing to touch it"
    [ "$(repo_slug "$origin")" = "$(repo_slug "$URL")" ] || die "$CLONE exists with origin $origin, not $URL; refusing to repurpose it"
    printf 'team seed: reusing the existing clone at %s\n' "$CLONE"
  else
    mkdir -p "$PROJECTS"
    git clone --quiet "$URL" "$CLONE" || die "git clone $URL failed"
    created=1
    printf 'team seed: cloned %s into %s\n' "$URL" "$CLONE"
  fi

  # 2. no-mistakes gate, as the project-management skill initializes it.
  if ! (cd "$CLONE" && no-mistakes init && no-mistakes doctor); then
    if [ "$created" -eq 1 ]; then
      rm -rf "$CLONE"
      die "no-mistakes init or doctor failed in the new clone; removed the clone this run created"
    fi
    die "no-mistakes init or doctor failed in $CLONE"
  fi

  # 3. Standing preferences and the integration branch.
  mkdir -p "$DATA"
  if [ ! -f "$SHARED" ]; then
    { shared_header; printf '\n'; shared_section "$dev" "$today"; } > "$SHARED"
    printf 'team seed: created %s with the Knowledge Hub team section\n' "$SHARED"
  elif grep -qxF "$SECTION_HEADING" "$SHARED"; then
    printf 'team seed: %s already has a Knowledge Hub team section; left unchanged\n' "$SHARED"
  else
    sep='\n'
    [ ! -s "$SHARED" ] || [ -z "$(tail -c 1 "$SHARED")" ] || sep='\n\n'
    { printf '%b' "$sep"; shared_section "$dev" "$today"; } >> "$SHARED"
    printf 'team seed: appended the Knowledge Hub team section to %s\n' "$SHARED"
  fi

  # 4. Registry entry last, so an interrupted run is retried by check.
  if [ ! -f "$REG" ]; then
    printf '# Projects\n\n' > "$REG"
  elif [ -s "$REG" ] && [ -n "$(tail -c 1 "$REG")" ]; then
    printf '\n' >> "$REG"
  fi
  printf -- '- %s [no-mistakes] - Precision-AI-Inc/knowledge-hub, Agent MVP team workflow (added %s)\n' "$NAME" "$today" >> "$REG"
  printf 'team seed: registered %s [no-mistakes] in %s, with %s recorded as its integration branch\n' "$NAME" "$REG" "$dev"
}

case "${1:-}" in
  check) shift; cmd_check "$@" ;;
  suggest) shift; cmd_suggest "$@" ;;
  apply) shift; cmd_apply "$@" ;;
  skip) shift; cmd_skip "$@" ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
