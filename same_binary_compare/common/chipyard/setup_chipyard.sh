#!/usr/bin/env bash
# ======================================================================================================================
# setup_chipyard.sh - a work copy of Chipyard at the pinned commit with the submodules a Rocket / BOOM simulator needs
# ======================================================================================================================
# PURPOSE  1. git clone ucb-bar/chipyard, check out CY_COMMIT (tag CY_TAG), check that HEAD really is CY_COMMIT
#          2. Chipyard's OWN minimal submodule init: scripts/init-submodules-no-riscv-tools.sh WITHOUT --full
#             (skips the toolchains, cva6 / ibex / sodor / gemmini / nvdla / ..., firesim recursion, linux sources).
#             A hand-made list is NOT used: build.sbt has withInitCheck projects that stop sbt if one is missing.
#          3. checks generators/boom = CY_BOOM_COMMIT, generators/rocket-chip = CY_ROCKET_COMMIT,
#             generators/testchipip = CY_TESTCHIPIP_COMMIT (optional, untested overrides: env CY_BOOM_OVERRIDE /
#             CY_ROCKET_OVERRIDE = a commit to check out instead, e.g. our src/ commits 53cf7ac / 052ab7b)
#          4. writes <dir>/.sbc_setup.txt (commits, submodule status) and <dir>/.sbc_ready
#          Skipped entirely when <dir>/.sbc_ready exists and HEAD = CY_COMMIT (re-runs are cheap).
#          Our Scala files are NOT installed here: build_sim.sh copies them in before every build.
# INPUTS   setup_chipyard.sh <dir>
# OUTPUTS  <dir> = Chipyard work copy (about 3-4 GB with the submodules); <dir>/.sbc_setup.txt
# TOOLS    git >= 1.8.5, bash.   NETWORK  github.com (Chipyard + about 30 submodule repositories)
# EXAMPLE  bash common/chipyard/setup_chipyard.sh $HOME/chipyard
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/chipyard.conf"
CY="${1:?usage: setup_chipyard.sh <dir>}"
die() { echo "ERROR setup_chipyard: $*" >&2; exit 1; }
command -v git > /dev/null || die "git not found"

if [ -f "$CY/.sbc_ready" ] && [ "$(git -C "$CY" rev-parse HEAD 2>/dev/null)" = "$CY_COMMIT" ]; then
  echo "chipyard: $CY already set up at $CY_COMMIT"; exit 0
fi
if [ ! -d "$CY/.git" ]; then
  echo "chipyard: cloning $CY_REPO ($CY_TAG) into $CY"
  git clone -q "$CY_REPO" "$CY"
fi
git -C "$CY" fetch -q --tags origin || true
git -C "$CY" -c advice.detachedHead=false checkout -q "$CY_COMMIT"
HEAD="$(git -C "$CY" rev-parse HEAD)"
[ "$HEAD" = "$CY_COMMIT" ] || die "Chipyard HEAD $HEAD, expected $CY_COMMIT"
TAGC="$(git -C "$CY" rev-parse "$CY_TAG^{commit}" 2>/dev/null || echo none)"
[ "$TAGC" = "$CY_COMMIT" ] || echo "WARNING: tag $CY_TAG points to $TAGC, not $CY_COMMIT (the commit is what counts)"

echo "chipyard: submodules (scripts/init-submodules-no-riscv-tools.sh, minimal; about 5-15 min)"
( cd "$CY" && ./scripts/init-submodules-no-riscv-tools.sh ) > "$CY/.sbc_submodules.log" 2>&1 \
  || { tail -30 "$CY/.sbc_submodules.log"; die "submodule init (see $CY/.sbc_submodules.log)"; }

override() {   # $1 path, $2 commit
  echo "chipyard: OVERRIDE $1 -> $2 (untested; the configs were checked against Chipyard's own pin)"
  git -C "$CY/$1" fetch -q origin "$2" || git -C "$CY/$1" fetch -q origin
  git -C "$CY/$1" -c advice.detachedHead=false checkout -q "$2"
}
[ -n "${CY_BOOM_OVERRIDE:-}" ] && override generators/boom "$CY_BOOM_OVERRIDE"
[ -n "${CY_ROCKET_OVERRIDE:-}" ] && override generators/rocket-chip "$CY_ROCKET_OVERRIDE"

check_sub() {  # $1 path, $2 expected, $3 override (may be empty)
  local got; got="$(git -C "$CY/$1" rev-parse HEAD 2>/dev/null || echo missing)"
  local want="${3:-$2}"
  [ "$got" = "$want" ] || die "$1 at $got, expected $want"
  echo "$1=$got"
}
{
  echo "chipyard_repo=$CY_REPO"; echo "chipyard_tag=$CY_TAG"; echo "chipyard_commit=$HEAD"
  check_sub generators/boom "$CY_BOOM_COMMIT" "${CY_BOOM_OVERRIDE:-}"
  check_sub generators/rocket-chip "$CY_ROCKET_COMMIT" "${CY_ROCKET_OVERRIDE:-}"
  check_sub generators/testchipip "$CY_TESTCHIPIP_COMMIT" ""
  [ -f "$CY/scripts/sbt-launch.jar" ] || die "no scripts/sbt-launch.jar in the Chipyard tree"
  echo "--- git submodule status ---"
  git -C "$CY" submodule status
} > "$CY/.sbc_setup.txt"
cat "$CY/.sbc_setup.txt" | head -8
touch "$CY/.sbc_ready"
echo "chipyard ready: $CY"
