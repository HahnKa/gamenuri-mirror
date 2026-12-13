#!/usr/bin/env bash
# 복제한 VM 에 "이 VM 이 누구인지"를 정해 준다: 호스트 이름 + netplan(고정 IP · 경로 · DNS) + /etc/hosts.
#   ./apply-identity.sh mgr1            # 만들어질 내용을 화면에 보여 준다 (아무것도 바꾸지 않음)
#   sudo ./apply-identity.sh mgr1 --apply
# 이름·주소는 vm-table.csv, 나머지 값은 common.env 에서 읽는다.
# 적용 뒤에는 `sudo netplan try` 로 확인한다 (설정이 틀려도 120초 뒤 자동으로 되돌아온다).
# devops 는 이미 설치되어 있어 대상이 아니다.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.env
source "$HERE/common.env"
OUT_ROOT="${OUT_ROOT:-}" # 시험용. 비워 두면 실제 /etc 를 쓴다.

vm="${1:-}"
apply=0
[ "${2:-}" = "--apply" ] && apply=1
if [ -z "$vm" ]; then
  echo "사용법: $0 <vm이름> [--apply]   (이름: $(tail -n +2 "$HERE/vm-table.csv" | cut -d, -f1 | tr '\n' ' '))" >&2
  exit 2
fi

row="$(awk -F, -v n="$vm" 'NR>1 && $1==n' "$HERE/vm-table.csv")"
if [ -z "$row" ]; then
  echo "vm-table.csv 에 없는 이름: $vm" >&2
  exit 1
fi
IFS=, read -r name pc ip role <<<"$row"
if [ "$role" = "existing" ]; then
  echo "$name 은 이미 설치된 VM 이라 건드리지 않는다." >&2
  exit 1
fi

case "$pc" in
  pc-a) gateway="$PCA_GW" ;;
  pc-b) gateway="$PCB_GW" ;;
  *) echo "pc 값 오류: $pc" >&2; exit 1 ;;
esac

lan_ip="" peer_net="" peer_lan_ip="" tmpl="$HERE/netplan/vm.yaml.tmpl"
if [ "$role" = "gateway" ]; then
  tmpl="$HERE/netplan/gateway.yaml.tmpl"
  if [ "$name" = "gw-a" ]; then
    lan_ip="$LAN_GW_A" peer_net="$PCB_NET" peer_lan_ip="$LAN_GW_B"
  else
    lan_ip="$LAN_GW_B" peer_net="$PCA_NET" peer_lan_ip="$LAN_GW_A"
  fi
fi

yaml="$(sed \
  -e "s|@@IP@@|$ip|g" \
  -e "s|@@INT_PREFIX@@|$INT_PREFIX|g" \
  -e "s|@@GATEWAY@@|$gateway|g" \
  -e "s|@@DNS_1@@|$DNS_1|g" \
  -e "s|@@DNS_2@@|$DNS_2|g" \
  -e "s|@@LAN_IP@@|$lan_ip|g" \
  -e "s|@@LAN_PREFIX@@|$LAN_PREFIX|g" \
  -e "s|@@LAN_ROUTER@@|$LAN_ROUTER|g" \
  -e "s|@@PEER_NET@@|$peer_net|g" \
  -e "s|@@PEER_LAN_IP@@|$peer_lan_ip|g" \
  "$tmpl")"
if grep -qE '@@[A-Z_]+@@' <<<"$yaml"; then
  echo "채우지 못한 값이 있다:" >&2
  grep -E '@@[A-Z_]+@@' <<<"$yaml" >&2
  exit 1
fi

echo "== $name ($pc, $role) =="
echo "-- hostname: $name"
echo "-- /etc/netplan/60-gamenuri.yaml"
echo "$yaml"

if [ "$apply" -eq 0 ]; then
  echo
  "$HERE/render-hosts.sh" "$pc"
  echo "(화면 출력만 했다. 반영하려면 --apply)" >&2
  exit 0
fi

if [ -z "$OUT_ROOT" ] && [ "$(id -u)" -ne 0 ]; then
  echo "root 로 실행해야 한다 (sudo)." >&2
  exit 1
fi

dir="$OUT_ROOT/etc/netplan"
mkdir -p "$dir"
printf '%s\n' "$yaml" >"$dir/60-gamenuri.yaml"
chmod 600 "$dir/60-gamenuri.yaml"
echo "썼음: $dir/60-gamenuri.yaml"

others="$(find "$dir" -maxdepth 1 -name '*.yaml' ! -name '60-gamenuri.yaml' | sort || true)"
if [ -n "$others" ]; then
  echo "주의: 아래 netplan 파일이 같이 남아 있어 설정이 겹칠 수 있다. 내용을 확인하고 이름을 바꿔 치운다 (예: mv 파일 파일.bak)."
  echo "$others"
fi

if [ -z "$OUT_ROOT" ]; then
  hostnamectl set-hostname "$name"
  echo "호스트 이름: $name"
fi
"$HERE/render-hosts.sh" "$pc" --apply

echo
echo "다음: sudo netplan try   (확인 뒤 Enter 로 확정)"
[ "$role" = "gateway" ] && echo "게이트웨이는 이어서 gateway-nat-firewall.sh 도 실행한다."
exit 0
