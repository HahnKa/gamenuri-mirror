#!/usr/bin/env bash
# Swarm 노드의 Docker 를 공식 저장소(docker-ce) 한 가지 버전으로 맞춘다 (Ubuntu 26.04).
#
#   sudo ./install-docker-ce.sh            화면에 할 일만 출력 (아무것도 바꾸지 않음)
#   sudo ./install-docker-ce.sh --apply    실제로 적용
#
# 왜: Ubuntu 기본 저장소의 docker.io(29.1.3)와 공식 docker-ce(29.10.x)가 VM마다 섞여 있었다.
#     클러스터 노드는 같은 버전이 안전하다. 버전을 고정(hold)해 한 대만 올라가는 일도 막는다.
# 주의: devops(Harbor·Gitea·CI 러너)에는 쓰지 않는다. Docker 가 재시작되면 이미지 저장소가 멈춘다.
#       Swarm 에 가입하기 전에 실행한다 (가입 뒤에는 데몬 재시작이 서비스에 영향).
# remove 만 쓰고 purge 는 쓰지 않는다: /etc/docker/certs.d (Harbor 인증서)와 docker 그룹이 남는다.
set -euo pipefail

VERSION="${DOCKER_VERSION:-5:29.10.1-1~ubuntu.26.04~resolute}"
KEYRING=/etc/apt/keyrings/docker.asc
LIST=/etc/apt/sources.list.d/docker.list

APPLY=0
[[ "${1:-}" == "--apply" ]] && APPLY=1
run() { if ((APPLY)); then "$@"; else echo "   (dry-run) $*"; fi; }

[ "$(id -u)" -eq 0 ] || { echo "sudo 로 실행하세요" >&2; exit 1; }
echo "== $(hostname): 현재 $(docker --version 2>/dev/null || echo 'Docker 없음') → 목표 docker-ce $VERSION =="

# 1) 공식 저장소 등록 (이미 있으면 건너뜀)
if [ ! -f "$LIST" ]; then
  run install -m 0755 -d /etc/apt/keyrings
  run curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$KEYRING"
  run chmod a+r "$KEYRING"
  if ((APPLY)); then
    echo "deb [arch=amd64 signed-by=$KEYRING] https://download.docker.com/linux/ubuntu resolute stable" > "$LIST"
  else
    echo "   (dry-run) $LIST 에 공식 저장소 한 줄 기록"
  fi
  run apt-get update
else
  echo "공식 저장소 이미 등록됨"
fi

# 2) Ubuntu 패키지 제거 (docker-compose-v2 가 docker-compose-plugin 과 같은 파일을 갖고 있어 충돌한다)
run systemctl stop docker docker.socket
run apt-get remove -y docker.io containerd runc docker-compose-v2

# 3) 같은 버전으로 설치 후 고정
run apt-get install -y \
  "docker-ce=$VERSION" "docker-ce-cli=$VERSION" "docker-ce-rootless-extras=$VERSION" containerd.io
run apt-mark hold docker-ce docker-ce-cli containerd.io

if ((APPLY)); then
  echo "== 확인 =="
  docker --version
  systemctl is-active docker
  docker ps
  ls /etc/docker/certs.d/ || true
fi
