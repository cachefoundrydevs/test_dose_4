#!/usr/bin/env bash
# ======================================================================================================================
# publish_to_test_dose_4.sh - copy the PUBLIC part of same_binary_compare into a checkout of the public test repository
# ======================================================================================================================
# PURPOSE  The workflow (ci/same_binary_compare.yml) calls the scripts from same_binary_compare/ of the public repository,
#          so the scripts, configs and READMEs go there too. NEVER copied: the four src/ folders (the cache copy in
#          1_/2_ src/ carries private comments; 3_/4_ src/ are large third-party trees the workflow clones itself),
#          results/ and work/ folders. This script copies only the allowed files, then checks the copy:
#            - no CR characters, no Windows drive-letter paths, no user home paths
#            - no word of the private list FORBIDDEN (env: a perl regex you give, e.g. FORBIDDEN='word1|word2|word3';
#              the list itself is deliberately not written in any file here)
#          It does not run git: you review, commit (with [skip ci] if other workflows change) and push yourself.
# INPUTS   $1 = path of the public repository checkout; env FORBIDDEN (required)
# OUTPUTS  <repo>/same_binary_compare/... and <repo>/.github/workflows/same_binary_compare.yml; a check report; exit 1
#          if any check fails (the copied files stay for inspection)
# EXAMPLE  FORBIDDEN='name1|company1' bash ci/publish_to_test_dose_4.sh ~/work/test_dose_4
# ======================================================================================================================
set -euo pipefail
TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${1:?usage: FORBIDDEN=regex publish_to_test_dose_4.sh <public repo checkout>}"
[ -n "${FORBIDDEN:-}" ] || { echo "ERROR: set FORBIDDEN to a perl regex of the private words (names, organisation, ...)" >&2; exit 1; }
[ -d "$DEST/.git" ] || { echo "ERROR: $DEST is not a git checkout" >&2; exit 1; }
[ -d "$DEST/coremark_trace" ] && [ -d "$DEST/cache_v7_freeze" ] || { echo "ERROR: $DEST does not look like the public test repository (coremark_trace/, cache_v7_freeze/)" >&2; exit 1; }
FILES=(
  README.md run_all.sh .gitattributes .gitignore results/.gitkeep
  common/README.md common/elf_tool.pl common/hash_binary.sh common/spike_trace.sh common/install_spike.sh common/collect.pl common/golden.txt
  1_cache_v8_pf_off/README.md 1_cache_v8_pf_off/run.sh 1_cache_v8_pf_off/config/replay.conf 1_cache_v8_pf_off/results/.gitkeep
  2_cache_v8_pf_on/README.md 2_cache_v8_pf_on/run.sh 2_cache_v8_pf_on/config/replay.conf 2_cache_v8_pf_on/results/.gitkeep
  3_cva6/README.md 3_cva6/run.sh 3_cva6/config/cva6.conf 3_cva6/config/dcache_shape.pl 3_cva6/config/measurement.patch 3_cva6/results/.gitkeep
  4_xiangshan/README.md 4_xiangshan/run.sh 4_xiangshan/config/xiangshan.conf 4_xiangshan/config/MinimalL1D64Config.scala 4_xiangshan/results/.gitkeep
  ci/same_binary_compare.yml ci/publish_to_test_dose_4.sh
)
mkdir -p "$DEST/same_binary_compare" "$DEST/.github/workflows"
for F in "${FILES[@]}"; do
  [ -f "$TOP/$F" ] || { echo "ERROR: missing $TOP/$F" >&2; exit 1; }
  mkdir -p "$DEST/same_binary_compare/$(dirname "$F")"
  cp "$TOP/$F" "$DEST/same_binary_compare/$F"
done
cp "$TOP/ci/same_binary_compare.yml" "$DEST/.github/workflows/same_binary_compare.yml"
BAD=0
while IFS= read -r -d '' F; do
  perl -ne '
    BEGIN { $f = shift @ARGV; $re = $ENV{FORBIDDEN}; }
    $n++;
    if (/\r/)                                   { print "$f:$n: CR character\n"; $bad++ }
    if (/(?<![\w\$])[A-Za-z]:[\/\\]\w+[\/\\]/)            { print "$f:$n: Windows path: $_"; $bad++ }
    if (m{/home/(?!runner\b)\w|[Cc]:[/\\]Users}) { print "$f:$n: home path: $_"; $bad++ }
    if (/$re/i)                                 { print "$f:$n: private word: $_"; $bad++ }
    END { exit($bad ? 1 : 0) }' "$F" "$F" || BAD=1
done < <(find "$DEST/same_binary_compare" "$DEST/.github/workflows/same_binary_compare.yml" -type f -print0)
if [ "$BAD" = 1 ]; then echo "CHECK FAILED: fix the lines above before committing"; exit 1; fi
echo "copied ${#FILES[@]} files + workflow into $DEST; checks passed (no CR, no private paths, no FORBIDDEN words)"
echo "next: cd $DEST && git status && git add same_binary_compare .github/workflows/same_binary_compare.yml && git commit && git push"
