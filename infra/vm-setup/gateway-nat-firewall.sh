#!/usr/bin/env bash
# gw-a · gw-b 에 임시로 거는 NAT + 방화벽 (남국의 정식 iptables 스크립트가 오기 전까지만 쓴다).
#   ./gateway-nat-firewall.sh gw-a                 # 실행할 명령을 화면에 보여 준다 (아무것도 바꾸지 않음)
#   sudo ./gateway-nat-firewall.sh gw-a --apply    # 적용. 180초 안에 --confirm 하지 않으면 INPUT 규칙이 자동으로 풀린다
#   sudo ./gateway-nat-firewall.sh gw-a --confirm  # 접속이 잘 되는 것을 확인한 뒤 규칙 유지를 확정
#   옵션: --with-haproxy  haproxy · keepalived 를 올린 뒤 쓴다 (443 과 gw 사이 VRRP 를 연다)
#
# 하는 일 (모두 이 스크립트가 만든 체인 GW_INPUT · GW_POST 안에서만 한다. 기본 정책(policy)은 바꾸지 않는다)
#  1) 포워딩 켜기 (ip_forward, ip_nonlocal_bind) - /etc/sysctl.d/99-gateway.conf
#  2) INPUT: 강의실 LAN(enp0s3) 쪽에서 게이트웨이 자신으로 들어오는 것은 SSH(22) · ICMP · 응답(ESTABLISHED,RELATED)만 허용
#            내부망(enp0s8) 쪽은 막지 않는다. FORWARD(PC 사이 통신)도 막지 않는다.
#  3) NAT: 내부망 출발 트래픽을 인터넷으로 나갈 때만 MASQUERADE.
#          목적지가 내부망 또는 우리 팀 주소(devops · gw-a · gw-b)면 NAT 하지 않는다.
#          LAN 전체(192.168.0.0/24)를 제외하면 안 된다: 공유기는 192.168.56.x 로 돌아오는 길을 몰라 DNS 응답이 끊긴다.
# Docker 를 올린 뒤의 DOCKER-USER 규칙, 영구 저장은 남국의 정식 스크립트에서 한다.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.env
source "$HERE/common.env"

usage() {
  echo "사용법: $0 <gw-a|gw-b> [--apply|--confirm] [--with-haproxy]" >&2
  exit 2
}

role="${1:-}"
[ -n "$role" ] || usage
shift
apply=0 confirm=0 with_haproxy=0
for a in "$@"; do
  case "$a" in
    --apply) apply=1 ;;
    --confirm) confirm=1 ;;
    --with-haproxy) with_haproxy=1 ;;
    *) usage ;;
  esac
done
case "$role" in
  gw-a) peer="$LAN_GW_B" ;;
  gw-b) peer="$LAN_GW_A" ;;
  *) usage ;;
esac

KEEP=/run/gw-fw-keep
REVERT_AFTER="${REVERT_AFTER:-180}"

if [ "$confirm" -eq 1 ]; then
  [ "$(id -u)" -eq 0 ] || { echo "root 로 실행해야 한다 (sudo)." >&2; exit 1; }
  touch "$KEEP"
  echo "확정함: 자동 해제를 취소했다. 재부팅 뒤에도 유지하려면 규칙을 저장해야 한다 (남국의 정식 스크립트 또는 netfilter-persistent)."
  exit 0
fi

if [ "$apply" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
  echo "root 로 실행해야 한다 (sudo)." >&2
  exit 1
fi

ipt() {
  if [ "$apply" -eq 1 ]; then iptables "$@"; else echo "+ iptables $*"; fi
}

echo "== $role (LAN 쪽 상대 게이트웨이: $peer) =="

# 1) sysctl
sysctl_body=$'net.ipv4.ip_forward=1\nnet.ipv4.ip_nonlocal_bind=1'
if [ "$apply" -eq 1 ]; then
  printf '%s\n' "$sysctl_body" >/etc/sysctl.d/99-gateway.conf
  sysctl -p /etc/sysctl.d/99-gateway.conf >/dev/null
  echo "sysctl 적용: /etc/sysctl.d/99-gateway.conf"
else
  echo "+ 쓰기: /etc/sysctl.d/99-gateway.conf"
  printf '%s\n' "$sysctl_body" | sed 's/^/    /'
  echo "+ sysctl -p /etc/sysctl.d/99-gateway.conf"
fi

# 2) INPUT (LAN 쪽만 제한)
ipt -N GW_INPUT 2>/dev/null || true
ipt -F GW_INPUT
ipt -A GW_INPUT -i "$LAN_IF" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
ipt -A GW_INPUT -i "$LAN_IF" -p icmp -j ACCEPT
ipt -A GW_INPUT -i "$LAN_IF" -p tcp --dport 22 -j ACCEPT
if [ "$with_haproxy" -eq 1 ]; then
  ipt -A GW_INPUT -i "$LAN_IF" -p tcp --dport 443 -j ACCEPT
  ipt -A GW_INPUT -i "$LAN_IF" -p 112 -s "$peer" -j ACCEPT # VRRP (keepalived)
fi
ipt -A GW_INPUT -i "$LAN_IF" -j DROP
if [ "$apply" -eq 1 ]; then
  iptables -C INPUT -j GW_INPUT 2>/dev/null || iptables -I INPUT 1 -j GW_INPUT
else
  echo "+ iptables -I INPUT 1 -j GW_INPUT   (이미 있으면 건너뜀)"
fi

# 3) NAT (인터넷으로 나갈 때만)
ipt -t nat -N GW_POST 2>/dev/null || true
ipt -t nat -F GW_POST
ipt -t nat -A GW_POST -d "$INT_NET" -j RETURN
for addr in "$LAN_DEVOPS" "$LAN_GW_A" "$LAN_GW_B"; do
  ipt -t nat -A GW_POST -d "$addr" -j RETURN
done
ipt -t nat -A GW_POST -j MASQUERADE
if [ "$apply" -eq 1 ]; then
  iptables -t nat -C POSTROUTING -s "$INT_NET" -o "$LAN_IF" -j GW_POST 2>/dev/null \
    || iptables -t nat -A POSTROUTING -s "$INT_NET" -o "$LAN_IF" -j GW_POST
else
  echo "+ iptables -t nat -A POSTROUTING -s $INT_NET -o $LAN_IF -j GW_POST   (이미 있으면 건너뜀)"
fi

if [ "$apply" -eq 0 ]; then
  echo
  echo "(화면 출력만 했다. 적용하려면 --apply)" >&2
  exit 0
fi

# 잠금 방지: 확정하지 않으면 INPUT 규칙만 자동으로 푼다 (NAT 는 그대로 둔다)
if [ "$REVERT_AFTER" -gt 0 ]; then
  rm -f "$KEEP"
  nohup bash -c "sleep $REVERT_AFTER; [ -e $KEEP ] || iptables -D INPUT -j GW_INPUT" >/dev/null 2>&1 &
  echo "${REVERT_AFTER}초 안에 다른 창에서 SSH 접속이 되는지 확인하고 '$0 $role --confirm' 을 실행한다."
  echo "확정하지 않으면 INPUT 규칙이 자동으로 풀린다 (잠겼을 때의 안전장치)."
fi
echo
iptables -S GW_INPUT
iptables -t nat -S GW_POST
