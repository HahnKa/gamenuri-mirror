#!/usr/bin/env bash
# 템플릿 VM 을 스냅샷 찍기 직전에 "복제해도 되는 상태"로 정리한다.
#   ./prepare-template.sh            # 할 일을 화면에 보여 준다 (아무것도 바꾸지 않음)
#   sudo ./prepare-template.sh --apply
# 끝나면 이 VM 은 켜 두지 말고 바로 poweroff 한다 (다시 켜면 machine-id 등이 새로 만들어진다).
#
# 정리하는 것과 이유
#  - /etc/docker/key.json : 복제본끼리 Docker 엔진 ID 가 같으면 Swarm 가입에서 문제가 생길 수 있다. 다음 시작 때 새로 만들어진다.
#  - SSH 호스트 키        : 복제본마다 달라야 한다. 지우면 SSH 로 접속할 수 없으므로, ssh 가 시작될 때마다
#                           없는 키만 만드는 설정(ssh.service 드롭인)을 넣는다. 복제 후 콘솔에서 ssh-keygen -A 를 할 필요가 없다.
#  - /etc/machine-id      : 비워 두면 복제본의 첫 부팅 때 새로 만들어진다.
#  - cloud-init           : 켜져 있으면 부팅 때 네트워크 설정(netplan)을 덮어쓰거나 호스트 이름을 되돌릴 수 있어 끈다.
# 하지 않는 것: Docker 이미지 · 사용자 · SSH 공개키 · /etc/hosts 는 그대로 둔다 (복제본이 이어받는다).
set -euo pipefail

apply=0
[ "${1:-}" = "--apply" ] && apply=1
if [ "$apply" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
  echo "root 로 실행해야 한다 (sudo)." >&2
  exit 1
fi

run() {
  if [ "$apply" -eq 1 ]; then "$@"; else echo "+ $*"; fi
}
put() { # put <경로> : 표준입력 내용을 파일로 쓴다
  local path="$1" body
  body="$(cat)"
  if [ "$apply" -eq 1 ]; then
    mkdir -p "$(dirname "$path")"
    printf '%s\n' "$body" >"$path"
    echo "썼음: $path"
  else
    echo "+ 쓰기: $path"
    printf '%s\n' "$body" | sed 's/^/    /'
  fi
}

# 0) Swarm 에 가입된 VM 이면 중단
if command -v docker >/dev/null 2>&1; then
  state="$(docker info --format '{{.Swarm.LocalNodeState}}' 2>/dev/null || echo unknown)"
  case "$state" in
    active | pending | locked)
      echo "이 VM 은 Swarm 에 가입되어 있다 (상태: $state). 'docker swarm leave' 로 나온 뒤 --apply 한다." >&2
      [ "$apply" -eq 1 ] && exit 1
      echo "(화면 출력은 계속 보여 준다)" >&2
      ;;
    inactive) ;;
    *) echo "참고: Swarm 상태를 확인하지 못했다 ($state). root 로 실행하면 확인된다." >&2 ;;
  esac
fi

# 1) Docker 엔진 ID
if command -v docker >/dev/null 2>&1; then
  run systemctl stop docker.socket docker
fi
run rm -f /etc/docker/key.json

# 2) cloud-init (있을 때만)
if [ -d /etc/cloud ]; then
  put /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg <<'EOF'
network: {config: disabled}
EOF
  run touch /etc/cloud/cloud-init.disabled
fi

# 3) SSH 호스트 키: 지우고, ssh 시작 때 없는 키를 만들도록 한다
put /etc/systemd/system/ssh.service.d/10-gamenuri-hostkeys.conf <<'EOF'
[Service]
ExecStartPre=
ExecStartPre=/usr/bin/ssh-keygen -A
ExecStartPre=/usr/sbin/sshd -t
EOF
run systemctl daemon-reload
run bash -c 'rm -f /etc/ssh/ssh_host_*'

# 4) machine-id
run truncate -s 0 /etc/machine-id
run rm -f /var/lib/dbus/machine-id
run ln -s /etc/machine-id /var/lib/dbus/machine-id

# 5) 찌꺼기
run apt-get clean
run journalctl --rotate
run journalctl --vacuum-time=1s
run bash -c "find /var/log -type f -name '*.gz' -delete"
run rm -f /root/.bash_history

echo
if [ "$apply" -eq 1 ]; then
  cat <<'EOF'
정리 완료. 남은 순서:
  1) VirtualBox 에서 NAT 어댑터(어댑터 2)를 제거한다.
  2) netplan 에 enp0s8(NAT) 항목이 남아 있다면 optional: true 인지 확인한다 (없으면 부팅이 길어진다).
  3) sudo poweroff  → VirtualBox 에서 스냅샷을 찍는다.
  4) 다른 PC 에도 필요하면 가상 장치로 내보내기(.ova) 후 가져온다.
  5) 복제할 때는 "모든 네트워크 어댑터의 MAC 주소 새로 생성"을 고른다.
EOF
else
  echo "(화면 출력만 했다. 적용하려면 --apply)" >&2
fi
