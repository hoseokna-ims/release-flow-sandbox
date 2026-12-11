#!/usr/bin/env bash
#
# carry-over·changelog 브랜치 귀속 검증 (FE-3586)
#
# carryover-branches.sh·changelog.mjs 는 머지 메시지에서 브랜치명을 꺼낸다. 예전 정규식은
# 앞쪽이 고정되지 않아 'sentry-autofix/X' 를 'fix/X' 로 잘라 읽었고(→ refresh 가 없는 브랜치
# 대신 옛 머지 기록으로 폴백), 'into <작업브랜치>' 쪽 이름까지 원본으로 오인했다. 또 carry-over
# 출력을 sort 해서 원래 staging 머지 순서가 아니라 알파벳순으로 다시 머지했다.
#
# 여기서 확인하는 것
#   ① 머지 메시지 형식별로 '머지 원본' 브랜치 이름 전체를 꺼내고, 허용 접두사 4종만 통과시키는가
#   ② carry-over 가 원래 staging 머지 순서(재머지는 마지막 위치)로 나오는가
#   ③ refresh-staging·new-staging 이 그 이름·순서를 그대로 쓰는가 (폴백·충돌 안내 포함)
#   ④ changelog(--staging·운영) 헤딩이 같은 규칙을 따르는가
#   ⑤ merge-staging 을 sentry-autofix/* 에서 인자 없이 실행할 수 있는가
#
# 사용법: bash scripts/test/staging-carryover.sh
#
source "$(dirname "$0")/lib/harness.sh"
harness_init staging-carryover

# ── 이 하네스 전용 헬퍼 ───────────────────────────────────────────────
# staging/0.1 라인만 만든다(fixture_staging 과 달리 작업 브랜치는 만들지 않는다).
# 끝나면 HEAD 는 develop 이다.
fixture_line() {
  fixture "$1"
  git switch -q -c staging/0.1 develop
  git push -q -u origin staging/0.1
  git switch -q develop
}

# mk_branch <브랜치> [파일] [기준=develop]
#   기준에서 브랜치를 따서 파일 하나를 커밋한다. 파일을 주지 않으면 브랜치마다 다른 파일을
#   고치므로 의도하지 않은 충돌이 나지 않는다(README 함정 6). HEAD 는 그 브랜치에 남는다.
mk_branch() {
  local BR="$1" F="${2:-}" FROM="${3:-develop}"
  [ -n "${F}" ] || F="$(printf '%s' "${BR}" | tr '/' '_').txt"
  git switch -q -c "${BR}" "${FROM}"
  echo "${BR}" > "${F}"; git add "${F}"; git commit -qm "feat: ${BR}"
}

# merge_to <대상> <ref> <머지 메시지> — 메시지 형식을 직접 지정한 --no-ff 머지.
# 픽스처 머지가 실패하면 조용히 넘어가지 않도록 실패 단언으로 남긴다.
merge_to() {
  git switch -q "$1"
  git merge -q --no-ff -m "$3" "$2" >/dev/null 2>&1 || ok "픽스처 머지 실패: $3" 1
}
stg() { merge_to staging/0.1 "$1" "$2"; }

# develop 을 다음 마이너(0.2.0)로 올려 push — release/hotfix finish 직후의 develop 을 흉내낸다.
# refresh-staging·new-staging 의 대상 라인이 staging/0.2 가 된다.
bump_develop() {
  git switch -q develop
  node scripts/bump-version.mjs 0.2.0 >/dev/null
  git add -A >/dev/null; git commit -qm "chore: release 0.2.0"
  git push -q origin develop
}

# carry-over 한 줄: "<브랜치>\t<커밋SHA>"
cl() { printf '%s\t%s' "$1" "$(git rev-parse "$2")"; }

# expect_eq <설명> <실제> <기대> — 여러 줄 출력을 '순서까지' 통째로 비교한다.
# grep 포함 여부로는 순서를 검사할 수 없다.
# 실패 시 비교 내용을 보여주되 전역 OUT 은 되돌려 둔다 — 뒤따르는 단언이 OUT 을 다시 쓴다.
expect_eq() {
  local ST_ SAVED="${OUT}"
  [ "$2" = "$3" ]; ST_=$?
  [ "${ST_}" -eq 0 ] || OUT="$(printf -- '--- 실제 ---\n%s\n--- 기대 ---\n%s' "$2" "$3")"
  ok "$1" "${ST_}"
  OUT="${SAVED}"
}

carry() { run "bash scripts/carryover-branches.sh staging/0.1"; }

# ══ C1  sentry-autofix 를 fix/ 로 잘라 읽지 않는다 ═══════════════════
case_hdr "C1  sentry-autofix/APP-6A 머지 → 이름 전체로 나옴"
fixture_line c1
mk_branch sentry-autofix/APP-6A
stg sentry-autofix/APP-6A "Merge branch 'sentry-autofix/APP-6A' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = sentry-autofix/APP-6A" "${OUT}" "$(cl sentry-autofix/APP-6A sentry-autofix/APP-6A)"
! printf '%s\n' "${OUT}" | grep -q '^fix/'; ok "fix/APP-6A 로 잘라 읽은 줄 없음" $?

# ══ C2  허용 목록 밖 접두사 ═════════════════════════════════════════
case_hdr "C2  bugfix/FE-1 머지 → 대상 아님 (fix/FE-1 로도 나오지 않음)"
fixture_line c2
mk_branch bugfix/FE-1
mk_branch feature/FE-2
stg bugfix/FE-1  "Merge branch 'bugfix/FE-1' into staging/0.1"
stg feature/FE-2 "Merge branch 'feature/FE-2' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = feature/FE-2 만" "${OUT}" "$(cl feature/FE-2 feature/FE-2)"

# ══ C3  기존 fix/ 브랜치 회귀 ═══════════════════════════════════════
case_hdr "C3  fix/1673 · fix/FE-575/datetimepicker → 이름 그대로"
fixture_line c3
mk_branch fix/1673
mk_branch fix/FE-575/datetimepicker
stg fix/1673                  "Merge branch 'fix/1673' into staging/0.1"
stg fix/FE-575/datetimepicker "Merge branch 'fix/FE-575/datetimepicker' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = fix/1673, fix/FE-575/datetimepicker" "${OUT}" \
  "$(cl fix/1673 fix/1673)"$'\n'"$(cl fix/FE-575/datetimepicker fix/FE-575/datetimepicker)"

# ══ C4 · C4b  PR 머지 형식 ═════════════════════════════════════════
case_hdr "C4  Merge pull request #1 from owner/feature/FE-9 → feature/FE-9"
fixture_line c4
mk_branch feature/FE-9
stg feature/FE-9 "Merge pull request #1 from owner/feature/FE-9"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = feature/FE-9" "${OUT}" "$(cl feature/FE-9 feature/FE-9)"

case_hdr "C4b Merge pull request #2 from owner/sentry-autofix/APP-1 → sentry-autofix/APP-1"
fixture_line c4b
mk_branch sentry-autofix/APP-1
stg sentry-autofix/APP-1 "Merge pull request #2 from owner/sentry-autofix/APP-1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = sentry-autofix/APP-1" "${OUT}" "$(cl sentry-autofix/APP-1 sentry-autofix/APP-1)"

# ══ C5  develop 을 작업 브랜치로 받은 머지 ═══════════════════════════
case_hdr "C5  develop 을 받은 머지 2종이 있는 작업 브랜치 → 각자 자기 tip 으로 나옴 (회귀)"
# 안쪽 머지의 ^2 는 develop 커밋이라 carry-over 에서는 원리상 제외된다. 그래서 이 케이스는 'into' 쪽
# 이름을 원본으로 읽는 결함을 잡지 못한다 — 그 성질은 C15(carry-over)와 C11c(changelog 귀속)가 지킨다.
fixture_line c5
mk_branch feature/FE-51
mk_branch feature/FE-52
git switch -q develop
echo d > d.txt; git add d.txt; git commit -qm "feat: develop 직접 커밋"
git push -q origin develop
merge_to feature/FE-51 origin/develop "Merge remote-tracking branch 'origin/develop' into feature/FE-51"
merge_to feature/FE-52 develop "Merge branch 'develop' of github.com:Owner/repo into feature/FE-52"
stg feature/FE-51 "Merge branch 'feature/FE-51' into staging/0.1"
stg feature/FE-52 "Merge branch 'feature/FE-52' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = feature/FE-51, feature/FE-52 (각 브랜치 tip)" "${OUT}" \
  "$(cl feature/FE-51 feature/FE-51)"$'\n'"$(cl feature/FE-52 feature/FE-52)"

# ══ C6 · C7  원래 머지 순서 ════════════════════════════════════════
case_hdr "C6  B → C → A 순서로 머지 → 출력도 B, C, A"
fixture_line c6
mk_branch feature/FE-61     # A
mk_branch feature/FE-62     # B
mk_branch feature/FE-63     # C
stg feature/FE-62 "Merge branch 'feature/FE-62' into staging/0.1"
stg feature/FE-63 "Merge branch 'feature/FE-63' into staging/0.1"
stg feature/FE-61 "Merge branch 'feature/FE-61' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 순서 = FE-62, FE-63, FE-61 (알파벳순 아님)" "${OUT}" \
  "$(cl feature/FE-62 feature/FE-62)"$'\n'"$(cl feature/FE-63 feature/FE-63)"$'\n'"$(cl feature/FE-61 feature/FE-61)"

case_hdr "C7  A1 → B → A2 (A 재머지) → A 는 한 번, 순서 B, A, SHA 는 A2"
# 알파벳순(A, B) · 첫 머지 위치(A, B) · 마지막 머지 위치(B, A) 가 모두 구분되는 구성이다.
fixture_line c7
mk_branch feature/FE-71     # A
A1="$(git rev-parse HEAD)"
mk_branch feature/FE-72     # B
stg feature/FE-71 "Merge branch 'feature/FE-71' into staging/0.1"
stg feature/FE-72 "Merge branch 'feature/FE-72' into staging/0.1"
git switch -q feature/FE-71
echo a2 > feature_FE-71.txt; git commit -qam "feat: FE-71 후속"
A2="$(git rev-parse HEAD)"
stg feature/FE-71 "Merge branch 'feature/FE-71' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = FE-72, FE-71(A2)" "${OUT}" \
  "$(cl feature/FE-72 feature/FE-72)"$'\n'"$(cl feature/FE-71 "${A2}")"
! printf '%s' "${OUT}" | grep -qF "${A1}"; ok "A1 SHA 는 나오지 않음" $?

# ══ C8  develop 에 이미 반영된 브랜치 ═══════════════════════════════
case_hdr "C8  develop 에 반영된 브랜치 → 제외"
fixture_line c8
mk_branch feature/FE-81
mk_branch feature/FE-82
stg feature/FE-81 "Merge branch 'feature/FE-81' into staging/0.1"
stg feature/FE-82 "Merge branch 'feature/FE-82' into staging/0.1"
git push -q origin staging/0.1
merge_to develop feature/FE-81 "Merge branch 'feature/FE-81' into develop"
git push -q origin develop
carry
expect_success
expect_eq "출력 = feature/FE-82 만" "${OUT}" "$(cl feature/FE-82 feature/FE-82)"

# ══ C9  refresh-staging: 살아 있는 sentry-autofix 브랜치 ════════════
case_hdr "C9  refresh-staging → origin/sentry-autofix 최신 tip · 폴백 없음 · 원래 이름·순서 · changelog 헤딩"
fixture_line c9
mk_branch sentry-autofix/APP-9B; git push -q -u origin sentry-autofix/APP-9B
mk_branch feature/FE-91;         git push -q -u origin feature/FE-91
stg sentry-autofix/APP-9B "Merge branch 'sentry-autofix/APP-9B' into staging/0.1"
stg feature/FE-91         "Merge branch 'feature/FE-91' into staging/0.1"
git push -q origin staging/0.1
# staging 머지 이후에 브랜치가 앞서 나간다 — 머지 기록(^2)이 아니라 이 tip 으로 머지돼야 한다.
git switch -q sentry-autofix/APP-9B
echo 9b2 > sentry-autofix_APP-9B.txt; git commit -qam "fix: APP-9B 후속"
git push -q origin sentry-autofix/APP-9B
TIP9B="$(git rev-parse HEAD)"
bump_develop
run "bash scripts/refresh-staging.sh"
expect_success
expect_absent "으로 carry-over 보존"            # 부재 단언 — 폴백(머지 기록) 경로를 타지 않는다
git fetch -q origin --prune
expect_eq "staging/0.2 머지 메시지·순서 = 원래와 같음" \
  "$(git log --reverse --merges --format=%s origin/develop..origin/staging/0.2)" \
  "Merge branch 'sentry-autofix/APP-9B' into staging/0.2"$'\n'"Merge branch 'feature/FE-91' into staging/0.2"
M9B="$(git log --merges --format=%H --fixed-strings --grep="'sentry-autofix/APP-9B'" origin/develop..origin/staging/0.2 | head -1)"
expect_eq "APP-9B 머지의 ^2 = origin 최신 tip" "$(git rev-parse -q --verify "${M9B:-none}^2")" "${TIP9B}"
OUT="$(git show origin/staging/0.2:STAGING_CHANGELOG.md 2>&1)"
expect_has "### sentry-autofix/APP-9B"
expect_absent "### fix/"

# ══ C10  refresh-staging: carry-over 머지 충돌 ═════════════════════
case_hdr "C10 refresh-staging 충돌 → 의도한 브랜치(APP-10A)에서 충돌 · 안내 명령이 올바른 이름·원래 순서"
# 실제 장애(0.83 → 0.84)의 모양: 10B 와 10A 가 같은 위치를 고친다. 원래 순서(10B → FE-101 → 10A)
# 에서는 10A 에서 충돌한다. 알파벳순으로 다시 머지하면 10B 에서 충돌한다.
fixture_line c10
mk_branch sentry-autofix/APP-10B conflict.txt; git push -q -u origin sentry-autofix/APP-10B
mk_branch feature/FE-101;                      git push -q -u origin feature/FE-101
mk_branch sentry-autofix/APP-10A conflict.txt; git push -q -u origin sentry-autofix/APP-10A
stg sentry-autofix/APP-10B "Merge branch 'sentry-autofix/APP-10B' into staging/0.1"
stg feature/FE-101         "Merge branch 'feature/FE-101' into staging/0.1"
# 10A 는 의도한 충돌 — 두 줄을 모두 남겨 해결한다(실제 9aefe1ffa 와 같은 방식).
git merge -q --no-ff sentry-autofix/APP-10A >/dev/null 2>&1; ST_=$?
[ "${ST_}" -ne 0 ]; ok "픽스처: staging/0.1 에서 APP-10A 머지가 충돌함" $?
printf 'sentry-autofix/APP-10B\nsentry-autofix/APP-10A\n' > conflict.txt
git add conflict.txt
git commit -qm "Merge branch 'sentry-autofix/APP-10A' into staging/0.1"
git push -q origin staging/0.1
bump_develop
run "bash scripts/refresh-staging.sh"
expect_blocked
expect_has "❌ carry-over 머지 충돌: sentry-autofix/APP-10A"
expect_has "yarn staging:merge sentry-autofix/APP-10B feature/FE-101 sentry-autofix/APP-10A"
expect_absent " fix/APP-10"                     # 부재 단언 — 잘라 읽은 이름이 안내에 섞이지 않는다
git fetch -q origin --prune
expect_same origin/staging/0.2 origin/develop    # 충돌 경로: origin 에는 빈 라인만

# ══ C11 · C11b  changelog 헤딩 ═════════════════════════════════════
case_hdr "C11 changelog --staging: 모든 머지 메시지 형식 → 올바른 헤딩만"
# 귀속되지 않은 커밋은 '현재 브랜치' 헤딩으로 묶인다. staging/0.1 에서 실행하면 그 헤딩
# (### staging/0.1)이 항상 생겨 '### staging/ 없음' 단언이 무의미해지므로, 임시 브랜치에서 실행한다.
fixture_line c11
mk_branch sentry-autofix/APP-11
mk_branch feature/FE-111
mk_branch feature/FE-112
mk_branch feature/FE-113
mk_branch feature/FE-114
mk_branch feature/FE-115
mk_branch feature/FE-116
mk_branch bugfix/FE-117
git switch -q develop
echo d > d.txt; git add d.txt; git commit -qm "feat: develop 직접 커밋"
git push -q origin develop
merge_to feature/FE-114 develop "Merge branch 'develop' of github.com-alias:Owner/repo into feature/FE-114"
merge_to feature/FE-115 origin/develop "Merge remote-tracking branch 'origin/develop' into feature/FE-115"
stg sentry-autofix/APP-11 "Merge branch 'sentry-autofix/APP-11' into staging/0.1"
stg feature/FE-111 "Merge branch feature/FE-111 into staging/0.1"
stg feature/FE-112 "Merge remote-tracking branch 'origin/feature/FE-112' into staging/0.1"
stg feature/FE-113 "Merge pull request #3 from owner/feature/FE-113"
stg feature/FE-114 "Merge branch 'feature/FE-114' into staging/0.1"
stg feature/FE-115 "Merge branch 'feature/FE-115' into staging/0.1"
merge_to feature/FE-116 staging/0.1 "Merge branch 'staging/0.1' into feature/FE-116"
stg feature/FE-116 "Merge branch 'feature/FE-116' into staging/0.1"
stg bugfix/FE-117 "Merge branch 'bugfix/FE-117' into staging/0.1"
git switch -q -c tmp/c11 staging/0.1
run "node scripts/changelog.mjs 0.1.99 --staging"
expect_success
OUT="$(grep '^###' STAGING_CHANGELOG.md 2>&1)"
expect_has "### sentry-autofix/APP-11"
expect_has "### feature/FE-111"                  # 따옴표 없는 형식
expect_has "### feature/FE-112"                  # remote-tracking 형식
expect_has "### feature/FE-113"                  # PR 형식
expect_has "### feature/FE-114"
# 수정 전 결과는 커밋 시각에 따라 달라진다. 같은 초에 몰리면 git log --reverse 가 안쪽 머지
# (Merge branch 'staging/0.1' into feature/FE-116)를 FE-115 의 staging 머지보다 먼저 처리하고, 수정 전
# 정규식이 그것을 FE-116 으로 읽어 FE-115 커밋을 가져간다. 시각이 떨어져 있으면 수정 전에도 통과한다.
# 수정 후에는 그 머지를 건너뛰므로 시각과 무관하게 통과한다.
expect_has "### feature/FE-115"
expect_has "### feature/FE-116"
expect_absent "### fix/"                         # 부재 단언 — APP-11·bugfix/FE-117 을 잘라 읽지 않는다
# 아래 두 부재 단언은 허용 목록 검사(WORK_BRANCH)를 제거하는 회귀를 막는 용도다. 수정 전 정규식은
# 접두사를 요구해 develop·staging/0.1 을 원래 읽지 않으므로 수정 전후를 구분하지는 않는다.
expect_absent "### staging/"
expect_absent "### develop"

case_hdr "C11b changelog 운영 모드: PR 머지 owner/sentry-autofix/APP-12 → ### sentry-autofix/APP-12"
fixture c11b
mk_branch sentry-autofix/APP-12
merge_to develop sentry-autofix/APP-12 "Merge pull request #4 from owner/sentry-autofix/APP-12"
run "node scripts/changelog.mjs 0.2.0"
expect_success
OUT="$(grep '^###' CHANGELOG.md 2>&1)"
expect_has "### sentry-autofix/APP-12"
expect_absent "### fix/"

case_hdr "C11c changelog 운영 모드: develop 을 받은 머지가 develop 직접 커밋을 작업 브랜치로 귀속시키지 않음"
# 실제 0.81→0.82 의 58346ab2f 와 같은 구성. develop 직접 커밋 D → feature/FE-118 이 origin/develop 을 받음
# → PR 로 develop 에 머지. 수정 전에는 안쪽 머지(into feature/FE-118)를 FE-118 로 읽어 D 를 FE-118 에
# 귀속시켰다. PR 머지의 ^1..^2 에는 D 가 없으므로(이미 develop 에 있다) 수정 후 D 는 현재 브랜치(develop)
# 헤딩으로 간다. 안쪽 머지는 PR 머지의 부모라 --reverse 에서 항상 먼저 처리되므로 커밋 시각과 무관하다.
fixture c11c
mk_branch feature/FE-118
git switch -q develop
echo d > d.txt; git add d.txt; git commit -qm "feat: develop 직접 커밋 D"
git push -q origin develop
merge_to feature/FE-118 origin/develop "Merge remote-tracking branch 'origin/develop' into feature/FE-118"
merge_to develop feature/FE-118 "Merge pull request #5 from owner/feature/FE-118"
run "node scripts/changelog.mjs 0.2.0"
expect_success
# section <헤딩> — CHANGELOG.md 에서 그 헤딩 아래 항목만(다음 헤딩 전까지) 꺼낸다.
section() { awk -v h="### $1" '$0 == h { f = 1; next } /^#/ { f = 0 } f' CHANGELOG.md; }
OUT="$(section develop)"
expect_has "feat: develop 직접 커밋 D"           # 현재 브랜치(develop) 헤딩 아래
OUT="$(section feature/FE-118)"
expect_has "feat: feature/FE-118"                # 섹션 추출이 실제로 동작하는지 확인
expect_absent "feat: develop 직접 커밋 D"        # 부재 단언 — feature/FE-118 아래에는 없다

# ══ C12  merge-staging 인자 없이 ═══════════════════════════════════
case_hdr "C12 sentry-autofix/* 에서 인자 없이 merge-staging → 머지 진행"
fixture_staging c12 sentry-autofix/APP-13
run "bash scripts/merge-staging.sh"
expect_success
expect_absent "사용법:"
expect_has "현재 브랜치 'sentry-autofix/APP-13'"
git fetch -q origin --prune
expect_eq "origin/staging/0.1 최신 머지 메시지" \
  "$(git log -1 --merges --format=%s origin/staging/0.1)" "Merge branch 'sentry-autofix/APP-13' into staging/0.1"
expect_ver 0.1.1
head_is sentry-autofix/APP-13

# ══ C13 · C14  기존 형식 회귀 ══════════════════════════════════════
case_hdr "C13 따옴표 없는 Merge branch feature/FE-7 into staging/0.1 → feature/FE-7"
fixture_line c13
mk_branch feature/FE-7
stg feature/FE-7 "Merge branch feature/FE-7 into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = feature/FE-7" "${OUT}" "$(cl feature/FE-7 feature/FE-7)"

case_hdr "C13b Merge remote-tracking branch 'origin/feature/FE-131' into staging/0.1 → feature/FE-131"
# origin/ 접두사를 떼는 단계를 지키는 케이스다. 떼지 않으면 'origin/feature/…' 가 허용 목록에서 탈락한다.
fixture_line c13b
mk_branch feature/FE-131
stg feature/FE-131 "Merge remote-tracking branch 'origin/feature/FE-131' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = feature/FE-131" "${OUT}" "$(cl feature/FE-131 feature/FE-131)"

case_hdr "C14 hotfix/FE-8 머지 → hotfix/FE-8"
fixture_line c14
mk_branch hotfix/FE-8
stg hotfix/FE-8 "Merge branch 'hotfix/FE-8' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = hotfix/FE-8" "${OUT}" "$(cl hotfix/FE-8 hotfix/FE-8)"

# ══ C15  staging 을 작업 브랜치로 받은 머지 ═════════════════════════
case_hdr "C15 Merge branch 'staging/0.1' into feature/FE-151 → FE-151 이 staging 커밋 SHA 로 나오지 않음"
# FE-151 이 staging 을 받은 뒤, 그 위에서 딴 후속 브랜치 FE-152 만 staging 에 머지된 상태.
# FE-151 자신의 staging 머지가 있으면 git log 가 그것을 먼저 만나 올바른 SHA 로 등록하므로,
# 안쪽 머지(into feature/FE-151)를 먼저 만나는 이 구성이어야 오인이 드러난다.
# 안쪽 머지의 ^2(staging tip)가 develop 밖이어야 하므로 FE-150 을 먼저 staging 에 올린다.
fixture_line c15
mk_branch feature/FE-150
mk_branch feature/FE-151
stg feature/FE-150 "Merge branch 'feature/FE-150' into staging/0.1"
merge_to feature/FE-151 staging/0.1 "Merge branch 'staging/0.1' into feature/FE-151"
mk_branch feature/FE-152 "" feature/FE-151
stg feature/FE-152 "Merge branch 'feature/FE-152' into staging/0.1"
git push -q origin staging/0.1
carry
expect_success
expect_eq "출력 = FE-150, FE-152 (FE-151 없음)" "${OUT}" \
  "$(cl feature/FE-150 feature/FE-150)"$'\n'"$(cl feature/FE-152 feature/FE-152)"

# ══ C16  carry-over 없음 ═══════════════════════════════════════════
case_hdr "C16 carry-over 대상 없음 → 빈 출력 · exit 0"
fixture_line c16
carry
expect_success
expect_eq "빈 출력" "${OUT}" ""

# ══ C17  new-staging 안내 목록 ═════════════════════════════════════
case_hdr "C17 new-staging 의 carry-over 안내 → 원래 머지 순서"
fixture_line c17
mk_branch feature/FE-171
mk_branch feature/FE-172
stg feature/FE-172 "Merge branch 'feature/FE-172' into staging/0.1"
stg feature/FE-171 "Merge branch 'feature/FE-171' into staging/0.1"
git push -q origin staging/0.1
bump_develop
run "bash scripts/new-staging.sh"
expect_success
expect_eq "안내 목록 = FE-172, FE-171" "$(printf '%s\n' "${OUT}" | sed -n 's/^     - //p')" \
  "feature/FE-172"$'\n'"feature/FE-171"

harness_summary
