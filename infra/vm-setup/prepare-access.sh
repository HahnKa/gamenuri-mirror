#!/usr/bin/env bash
# 구축 VM 접근 준비: /etc/hosts · Harbor 인증서 신뢰 · 팀원 계정. 여러 번 실행해도 안전(멱등).
#
#   sudo ./prepare-access.sh            화면에 할 일만 출력 (아무것도 바꾸지 않음)
#   sudo ./prepare-access.sh --apply    실제로 적용 (팀원 계정 비밀번호는 adduser 가 직접 묻는다)
#
# 사전 준비: Harbor 인증서 파일을 /tmp/harbor.crt 에 둔다 (devops 의 harbor.crt).
# 비밀번호·키는 이 파일에 없다. 계정 비밀번호는 실행 중에 사람이 입력한다.
set -euo pipefail

CRT="${HARBOR_CRT:-/tmp/harbor.crt}"
HARBOR=harbor.gamenuri.internal:8443
HOSTS_LINE='192.168.0.240 harbor.gamenuri.internal git.gamenuri.internal'
USERS=(junyoung hahnka namguk skxorud)

APPLY=0
[[ "${1:-}" == "--apply" ]] && APPLY=1
run() { if ((APPLY)); then "$@"; else echo "   (dry-run) $*"; fi; }

[ "$(id -u)" -eq 0 ] || { echo "sudo 로 실행하세요" >&2; exit 1; }
[ -f "$CRT" ] || { echo "$CRT 없음 (devops 의 harbor.crt 를 먼저 가져오세요)" >&2; exit 1; }
echo "== 이 VM: $(hostname)  ($([[ $APPLY == 1 ]] && echo 적용 || echo 화면 출력만)) =="

# 1) hosts
if ! grep -q 'harbor.gamenuri.internal' /etc/hosts; then
  echo "hosts 추가: $HOSTS_LINE"
  ((APPLY)) && echo "$HOSTS_LINE" >> /etc/hosts
else
  echo "hosts 이미 있음"
fi

# 2) Docker 가 Harbor 를 믿게 함 (Docker 재시작 불필요)
run mkdir -p "/etc/docker/certs.d/$HARBOR"
run install -m 644 "$CRT" "/etc/docker/certs.d/$HARBOR/ca.crt"

# 3) OS 가 Harbor 를 믿게 함 (curl 등)
if command -v update-ca-certificates >/dev/null; then      # Ubuntu
  run install -m 644 "$CRT" /usr/local/share/ca-certificates/harbor.crt
  run update-ca-certificates
elif command -v update-ca-trust >/dev/null; then           # Rocky
  run install -m 644 "$CRT" /etc/pki/ca-trust/source/anchors/harbor.crt
  run update-ca-trust
fi

# 4) 팀원 계정 (sudo + docker 그룹)
ADMIN_GROUP=sudo
getent group wheel >/dev/null && ADMIN_GROUP=wheel
for u in "${USERS[@]}"; do
  if id "$u" >/dev/null 2>&1; then
    echo "$u 이미 있음"
  elif ((APPLY)); then
    if [ -f /etc/debian_version ] && command -v adduser >/dev/null; then
      adduser "$u"
    else
      useradd -m -s /bin/bash "$u"; passwd "$u"
    fi
  else
    echo "   (dry-run) 계정 생성: $u"
  fi
  if ((APPLY)); then
    usermod -aG "$ADMIN_GROUP" "$u"
    getent group docker >/dev/null && usermod -aG docker "$u"
  fi
done

if ((APPLY)); then
  echo "== 확인 =="
  curl -sS -o /dev/null -w 'harbor https: %{http_code}\n' "https://${HARBOR%%:*}:8443/" || echo "curl 실패"
  for u in "${USERS[@]}"; do id "$u"; done
fi
