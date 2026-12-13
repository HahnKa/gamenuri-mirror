#!/usr/bin/env bash
# /etc/hosts 에 넣을 이름 목록을 PC 별로 만든다. 기본은 화면 출력만 한다.
#   ./render-hosts.sh pc-a            # PC-A 에 있는 VM 용 (화면 출력)
#   ./render-hosts.sh pc-b --apply    # PC-B 용을 /etc/hosts 의 관리 구간에 반영 (root 필요)
# 두 벌의 차이는 devops(Harbor · Gitea) 주소뿐이다.
#   PC-A VM → 192.168.56.10 (host-only 로 바로)   PC-B VM → 192.168.0.240 (devops 브리지 주소)
# 관리 구간(# BEGIN/END gamenuri-vm-setup) 밖의 내용은 건드리지 않는다. 여러 번 실행해도 같은 결과가 된다.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.env
source "$HERE/common.env"
OUT_ROOT="${OUT_ROOT:-}" # 시험용. 비워 두면 실제 /etc/hosts 를 쓴다.
BEGIN="# BEGIN gamenuri-vm-setup"
END="# END gamenuri-vm-setup"

usage() {
  echo "사용법: $0 <pc-a|pc-b> [--apply]" >&2
  exit 2
}

pc="${1:-}"
apply=0
[ "${2:-}" = "--apply" ] && apply=1
case "$pc" in
  pc-a) devops_ip="$DEVOPS_INT" ;;
  pc-b) devops_ip="$LAN_DEVOPS" ;;
  *) usage ;;
esac

block() {
  echo "$BEGIN ($pc)"
  tail -n +2 "$HERE/vm-table.csv" | while IFS=, read -r name _pc ip _role; do
    if [ "$name" = "devops" ]; then
      echo "$devops_ip devops $DEVOPS_NAMES"
    else
      echo "$ip $name"
    fi
  done
  echo "$END"
}

if [ "$apply" -eq 0 ]; then
  block
  echo "# (화면 출력만 했다. 반영하려면 --apply)" >&2
  exit 0
fi

if [ -z "$OUT_ROOT" ] && [ "$(id -u)" -ne 0 ]; then
  echo "root 로 실행해야 한다 (sudo)." >&2
  exit 1
fi

hosts="$OUT_ROOT/etc/hosts"
mkdir -p "$(dirname "$hosts")"
touch "$hosts"
[ -e "$hosts.bak-gamenuri" ] || cp "$hosts" "$hosts.bak-gamenuri"

tmp="$(mktemp)"
sed "/^$BEGIN/,/^$END/d" "$hosts" >"$tmp"
block >>"$tmp"
cat "$tmp" >"$hosts"
rm -f "$tmp"
echo "반영함: $hosts (원본은 $hosts.bak-gamenuri)"
