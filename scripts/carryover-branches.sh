#!/usr/bin/env bash
#
# carry-over 브랜치 목록 산출 (공유 헬퍼).
#   carry-over = (이전 staging 에 머지된 브랜치) − (이미 develop 에 반영된 브랜치)
#   = "이전 staging 에선 테스트 중이었지만 이번 릴리스(develop)엔 아직 안 들어간" 작업 브랜치.
#
# 판별: origin/develop..origin/<staging> 의 머지 커밋 중 머지 원본이 허용 접두사 4종
#   (feature|hotfix|fix|sentry-autofix)인 것에서,
#   도입 tip(^2)이 origin/develop 의 ancestor 가 아닌 것만 (브랜치명은 머지 메시지에서 추출 → 삭제 무관).
#
# 사용법: bash scripts/carryover-branches.sh <staging-ref>   # 예: staging/0.23
#   출력: "<브랜치명>\t<도입 tip(^2) 커밋SHA>" 한 줄에 하나 (브랜치별 최신 머지, 정렬). 없으면 빈 출력.
#   SHA 를 함께 내보내는 이유: 브랜치가 origin 에서 삭제돼도 머지 기록(^2)으로 carry-over 를
#   보존할 수 있게 한다(refresh-staging 의 폴백). ※ git fetch 는 호출자 책임.
#
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

LATEST="${1:-}"
[ -n "${LATEST}" ] || { echo "사용법: bash scripts/carryover-branches.sh <staging-ref>" >&2; exit 1; }
# 'staging/0.23' / '0.23' / 'origin/staging/0.23' 모두 허용 → origin/staging/<line> 으로 정규화
LINE="${LATEST#origin/}"; LINE="${LINE#staging/}"
STAGING_REF="origin/staging/${LINE}"
git rev-parse --verify --quiet "${STAGING_REF}" >/dev/null \
  || { echo "❌ staging ref 없음: ${STAGING_REF}" >&2; exit 1; }

# 머지 메시지에서 '머지 원본' 브랜치 이름 전체를 꺼낸다('into' 뒤의 대상 브랜치는 읽지 않는다).
#   Merge branch 'X' into Y / Merge branch X into Y         → X
#   Merge remote-tracking branch 'origin/X' into Y          → X
#   Merge pull request #N from Owner/X                      → X
#   Merge branches 'A' and 'B' … (octopus) · Merge tag …    → 없음
# 꺼낸 이름 전체가 허용 목록과 맞아야 한다 — 앞쪽을 고정하지 않으면 'sentry-autofix/X' 를
# 'fix/X' 로 잘라 읽는다(FE-3586). develop·staging/* 같은 원본은 여기서 탈락한다.
WORK_BRANCH_RE='^(feature|hotfix|fix|sentry-autofix)/[A-Za-z0-9._/-]+$'

merge_source_branch() {  # $1=머지 커밋 제목 → 작업 브랜치명(없으면 빈 출력)
  local s="$1" br=""
  case "${s}" in
    "Merge pull request #"*" from "*)
      br="${s#* from }"; br="${br#*/}"; br="${br%% *}" ;;
    "Merge branch "*|"Merge remote-tracking branch "*)
      br="${s#Merge }"; br="${br#remote-tracking }"; br="${br#branch }"
      case "${br}" in
        "'"*) br="${br#\'}"; br="${br%%\'*}" ;;   # 따옴표 형식
        *)    br="${br%% *}" ;;                   # 따옴표 없는 형식
      esac
      br="${br#origin/}" ;;
  esac
  # 정규식 변수에 따옴표를 붙이면 문자열 비교가 된다. 불일치가 set -e 로 번지지 않게 if 로 감싼다.
  if [[ "${br}" =~ ${WORK_BRANCH_RE} ]]; then printf '%s' "${br}"; fi
  return 0
}

CARRY=""
SEEN=" "
while IFS=$'\x1f' read -r hash subject; do
  br="$(merge_source_branch "${subject}")"
  [ -z "${br}" ] && continue
  case "${SEEN}" in *" ${br} "*) continue ;; esac  # 같은 브랜치는 최신 머지만 (git log 는 최신순)
  p2="$(git rev-parse "${hash}^2" 2>/dev/null)" || continue
  git merge-base --is-ancestor "${p2}" origin/develop && continue  # 이미 develop 반영 → 제외
  SEEN="${SEEN}${br} "
  CARRY="${CARRY}$(printf '%s\t%s' "${br}" "${p2}")"$'\n'
done < <(git log "origin/develop..${STAGING_REF}" --merges --pretty='%H%x1f%s')

printf '%s' "${CARRY}" | sed '/^$/d' | sort
