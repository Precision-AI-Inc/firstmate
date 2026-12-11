#!/usr/bin/env bash
# tests/team-knowledge-hub-seed.test.sh - behavior tests for the Knowledge Hub
# team fork's seed, team/knowledge-hub/seed.sh: the first-start check, the
# registry line read back through bin/fm-project-mode.sh, the captain-shared
# section and its required header, idempotence, never overwriting an existing
# entry, preference, or foreign clone, and rollback of a clone whose no-mistakes
# init failed. The clone source is a local bare repository and no-mistakes is a
# recording stub, so nothing reaches the network.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=bin/fm-config-inherit-lib.sh
. "$ROOT/bin/fm-config-inherit-lib.sh"

SEED="$ROOT/team/knowledge-hub/seed.sh"
PROJECT_MODE="$ROOT/bin/fm-project-mode.sh"
TMP_ROOT=$(fm_test_tmproot team-knowledge-hub-seed-tests)
fm_git_identity fmtest fmtest@example.invalid

# A local stand-in for github.com/Precision-AI-Inc/knowledge-hub.
fm_git_init_commit "$TMP_ROOT/src/knowledge-hub"
git clone --quiet --bare "$TMP_ROOT/src/knowledge-hub" "$TMP_ROOT/src/knowledge-hub.git"
KH_URL="file://$TMP_ROOT/src/knowledge-hub.git"

FAKEBIN=$(fm_fakebin "$TMP_ROOT")
cat > "$FAKEBIN/no-mistakes" <<'SH'
#!/usr/bin/env bash
printf '%s %s\n' "$PWD" "$*" >> "$FM_TEST_NM_LOG"
[ "${FM_TEST_NM_FAIL:-}" != "$1" ] || exit 1
exit 0
SH
chmod +x "$FAKEBIN/no-mistakes"

new_home() {  # <name> -> home path
  local home="$TMP_ROOT/$1"
  mkdir -p "$home/data" "$home/config"
  printf '%s\n' "$home"
}

seed() {  # <home> <args...>
  local home=$1
  shift
  env -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE \
    FM_HOME="$home" FM_TEAM_KH_URL="$KH_URL" FM_TEST_NM_LOG="$home/nm.log" \
    PATH="$FAKEBIN:$PATH" "$SEED" "$@"
}

mode_of() {  # <home> [flag]
  FM_DATA_OVERRIDE="$1/data" "$PROJECT_MODE" ${2:+"$2"} knowledge-hub 2>/dev/null
}

snapshot() {  # <home>: the seed-owned records and the clone's identity
  local home=$1
  cat "$home/data/projects.md" "$home/data/captain-shared.md" 2>/dev/null
  git -C "$home/projects/knowledge-hub" rev-parse HEAD 2>/dev/null
}

test_fresh_home_applies_every_setting() {
  local home out shared missing
  home=$(new_home fresh)
  out=$(seed "$home" check)
  assert_contains "$out" "TEAM_SEED: " "a fresh home did not get the first-start pointer"
  assert_contains "$out" "apply --dev-branch" "the pointer does not name the apply step"

  seed "$home" apply --dev-branch dev-octo >/dev/null || fail "apply failed on a fresh home"
  [ "$(git -C "$home/projects/knowledge-hub" remote get-url origin)" = "$KH_URL" ] || fail "the clone's origin is not the knowledge-hub source"
  grep -q "^$home/projects/knowledge-hub init\$" "$home/nm.log" || fail "no-mistakes init did not run in the clone"
  grep -q "^$home/projects/knowledge-hub doctor\$" "$home/nm.log" || fail "no-mistakes doctor did not run in the clone"

  [ "$(mode_of "$home")" = "no-mistakes off" ] || fail "registry line does not resolve to full pipeline without yolo: $(mode_of "$home")"
  [ "$(mode_of "$home" --branch-prefix)" = "fm/" ] || fail "registry line set a branch prefix"
  [ "$(mode_of "$home" --forge)" = "none" ] || fail "registry line set a forge"
  grep -Eq '^- knowledge-hub \[no-mistakes\] - .+ \(added [0-9]{4}-[0-9]{2}-[0-9]{2}\)$' "$home/data/projects.md" \
    || fail "registry line is not in the fm-project-mode format: $(cat "$home/data/projects.md")"

  shared="$home/data/captain-shared.md"
  missing=$(shared_captain_header_valid "$shared") || fail "created captain-shared.md lacks its required header phrase: $missing"
  [ "$(grep -cxF '## Knowledge Hub team' "$shared")" = 1 ] || fail "captain-shared.md lacks exactly one team section"
  # shellcheck disable=SC2016 # literal backticks in the recorded branch line
  assert_contains "$(cat "$shared")" '- knowledge-hub: `dev-octo`' "dev-octo is not recorded as an integration branch"
  assert_contains "$(cat "$shared")" 'Agent MVP team workflow' "the workflow preference is missing"
  assert_contains "$(cat "$shared")" '-- --merge' "the merge-commit preference is missing"
  assert_contains "$(cat "$shared")" '--base-branch' "the explicit-branch preference is missing"
  assert_contains "$(cat "$shared")" 'not in Jira' "the GitHub-issues preference is missing"

  [ -z "$(seed "$home" check)" ] || fail "check still prints a pointer after apply"
  pass "apply clones, initializes, registers no-mistakes without yolo, and writes the team section once"
}

test_apply_is_idempotent() {
  local home before after out
  home=$(new_home idempotent)
  seed "$home" apply --dev-branch dev-octo >/dev/null || fail "first apply failed"
  before=$(snapshot "$home")
  : > "$home/nm.log"
  out=$(seed "$home" apply --dev-branch dev-other) || fail "second apply failed"
  after=$(snapshot "$home")
  assert_contains "$out" "already registered" "second apply did not report that nothing changed"
  [ "$before" = "$after" ] || fail "second apply changed the registry, the preferences, or the clone"
  [ ! -s "$home/nm.log" ] || fail "second apply ran no-mistakes again"
  pass "a second apply changes nothing"
}

test_existing_records_are_never_overwritten() {
  local home reg_before shared_before
  home=$(new_home keep)
  printf '# Projects\n\n- other [direct-PR] - another project (added 2026-01-01)\n' > "$home/data/projects.md"
  printf '# Shared captain preferences\n\nmine, not the seed'"'"'s\n- keep this bullet' > "$home/data/captain-shared.md"
  reg_before=$(cat "$home/data/projects.md")
  shared_before=$(cat "$home/data/captain-shared.md")
  seed "$home" apply --dev-branch dev-octo >/dev/null || fail "apply failed beside existing records"
  case "$(cat "$home/data/projects.md")" in
    "$reg_before"$'\n'"- knowledge-hub [no-mistakes] "*) ;;
    *) fail "existing registry content was not kept byte for byte ahead of the new line: $(cat "$home/data/projects.md")" ;;
  esac
  case "$(cat "$home/data/captain-shared.md")" in
    "$shared_before"$'\n\n## Knowledge Hub team'*) ;;
    *) fail "existing captain-shared content was not kept byte for byte ahead of the section" ;;
  esac
  [ "$(mode_of "$home" ; FM_DATA_OVERRIDE="$home/data" "$PROJECT_MODE" other 2>/dev/null)" = "no-mistakes off"$'\n'"direct-PR off" ] \
    || fail "the registry no longer resolves both projects"

  home=$(new_home keep-section)
  printf '# Shared captain preferences\n\n## Knowledge Hub team\n\n- my own wording\n' > "$home/data/captain-shared.md"
  shared_before=$(cat "$home/data/captain-shared.md")
  seed "$home" apply --dev-branch dev-octo >/dev/null || fail "apply failed beside an existing team section"
  [ "$(cat "$home/data/captain-shared.md")" = "$shared_before" ] || fail "an existing team section was rewritten"

  home=$(new_home registered)
  printf '# Projects\n\n- knowledge-hub [direct-PR +yolo] - registered by hand (added 2026-01-01)\n' > "$home/data/projects.md"
  reg_before=$(cat "$home/data/projects.md")
  [ -z "$(seed "$home" check)" ] || fail "check prints a pointer in a home that already registers knowledge-hub"
  seed "$home" apply --dev-branch dev-octo >/dev/null || fail "apply failed in a registered home"
  [ "$(cat "$home/data/projects.md")" = "$reg_before" ] || fail "an existing registration was changed"
  if [ -e "$home/data/captain-shared.md" ] || [ -e "$home/projects" ]; then fail "a registered home gained preferences or a clone"; fi
  pass "existing registry lines, preferences, team sections, and registrations are never overwritten"
}

test_foreign_clone_is_refused_and_own_clone_reused() {
  local home saved_url
  home=$(new_home foreign)
  fm_git_init_commit "$home/projects/knowledge-hub"
  git -C "$home/projects/knowledge-hub" remote add origin https://github.com/example/not-knowledge-hub.git
  seed "$home" apply --dev-branch dev-octo >/dev/null 2>&1 && fail "apply reused a clone of another repository"
  if [ -e "$home/data/projects.md" ] || [ -e "$home/data/captain-shared.md" ]; then fail "a refused apply still wrote records"; fi
  [ -d "$home/projects/knowledge-hub/.git" ] || fail "a refused apply touched the foreign clone"

  home=$(new_home reuse)
  git clone --quiet "$KH_URL" "$home/projects/knowledge-hub"
  git -C "$home/projects/knowledge-hub" remote set-url origin git@github.com:Precision-AI-Inc/knowledge-hub.git
  saved_url=$KH_URL
  KH_URL=https://github.com/Precision-AI-Inc/knowledge-hub
  seed "$home" apply --dev-branch dev-octo >/dev/null || fail "apply did not reuse an existing clone of the same repository"
  KH_URL=$saved_url
  [ "$(mode_of "$home")" = "no-mistakes off" ] || fail "reusing a clone did not register it"
  pass "a clone of another repository is refused and a clone of knowledge-hub is reused"
}

test_failed_init_rolls_back_the_new_clone() {
  local home
  home=$(new_home rollback)
  FM_TEST_NM_FAIL=doctor seed "$home" apply --dev-branch dev-octo >/dev/null 2>&1 && fail "apply succeeded although no-mistakes doctor failed"
  [ ! -e "$home/projects/knowledge-hub" ] || fail "the clone this run created was left behind"
  if [ -e "$home/data/projects.md" ] || [ -e "$home/data/captain-shared.md" ]; then fail "a failed apply still wrote records"; fi
  assert_contains "$(seed "$home" check)" "TEAM_SEED: " "a failed apply stopped the pointer"
  seed "$home" apply --dev-branch dev-octo >/dev/null || fail "a retry after a failed init did not finish"
  pass "a failed no-mistakes init removes only the new clone and the retry finishes"
}

test_refusals_and_skip() {
  local home bad
  home=$(new_home refusals)
  for bad in octo dev- dev-a/b 'dev-a b' dev-.x; do
    seed "$home" apply --dev-branch "$bad" >/dev/null 2>&1 && fail "apply accepted the branch name '$bad'"
  done
  seed "$home" apply >/dev/null 2>&1; [ $? -eq 2 ] || fail "apply without --dev-branch is not a usage error"
  [ ! -e "$home/data/projects.md" ] || fail "a refused apply wrote the registry"

  home=$(new_home secondmate)
  printf 'issue-42\n' > "$home/.fm-secondmate-home"
  [ -z "$(seed "$home" check)" ] || fail "check prints a pointer in a secondmate home"
  seed "$home" apply --dev-branch dev-octo >/dev/null 2>&1 && fail "apply ran in a secondmate home"

  home=$(new_home skip)
  seed "$home" skip >/dev/null || fail "skip failed"
  [ -z "$(seed "$home" check)" ] || fail "check prints a pointer after skip"
  rm "$home/config/team-knowledge-hub-seed-skipped"
  assert_contains "$(seed "$home" check)" "TEAM_SEED: " "removing the skip record did not bring the pointer back"
  pass "invalid branch names, secondmate homes, and a skipped home are left alone"
}

test_suggest_reads_the_github_login() {
  local home fake
  home=$(new_home suggest)
  fake=$(fm_fakebin "$home")
  printf '#!/usr/bin/env bash\n[ "$*" = "api user --jq .login" ] && echo octo-cat\n' > "$fake/gh"
  chmod +x "$fake/gh"
  [ "$(PATH="$fake:$PATH" seed "$home" suggest)" = "dev-octo-cat" ] || fail "suggest did not print dev-<login>"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$fake/gh"
  PATH="$fake:$PATH" seed "$home" suggest >/dev/null 2>&1 && fail "suggest succeeded without a GitHub login"
  pass "suggest prints dev-<GitHub login> and fails without one"
}

fm_test_run \
  test_fresh_home_applies_every_setting \
  test_apply_is_idempotent \
  test_existing_records_are_never_overwritten \
  test_foreign_clone_is_refused_and_own_clone_reused \
  test_failed_init_rolls_back_the_new_clone \
  test_refusals_and_skip \
  test_suggest_reads_the_github_login
