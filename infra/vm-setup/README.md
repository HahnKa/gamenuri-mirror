# vm-setup — 구축 VM(Ubuntu 26.04) 설치 도우미

「겜누리 VM 구축 워크북」의 반복 작업을 파일로 만든 것이다. 주소·이름은 `vm-table.csv`와 `common.env` 두 파일에만 있다.

> **OS 주의:** 이 폴더는 **새 Docker 프로젝트의 VM(Ubuntu 26.04, netplan, 192.168.56.x)** 용이다.
> `infra/network/`, `infra/hosts`, `docs/network.md`(Rocky Linux 10, nmcli, 10.0.x)는 이전 프로젝트 VM용이라 그대로 두었다.
> 이전 스크립트를 새 주소에 그대로 실행하지 않는다 (`deploy/targets/README.md`).

## 안전 규칙
- 모든 스크립트는 **기본이 화면 출력(dry-run)** 이다. `--apply`를 붙여야 실제로 바꾼다.
- 비밀번호·키·토큰은 이 폴더에 없다.
- `--apply`는 root(sudo)가 필요하다. VM에서 실행하기 전에 화면 출력으로 먼저 내용을 확인한다.

## 파일
| 파일 | 하는 일 |
|---|---|
| `vm-table.csv` | VM 15대의 이름 · 소속 PC · 내부 IP · 역할 |
| `common.env` | 게이트웨이 · LAN · DNS · devops 이름 등 공통 값 |
| `prepare-template.sh` | 템플릿 VM을 스냅샷 직전 상태로 정리 (machine-id, SSH 호스트 키, Docker 엔진 ID, cloud-init) |
| `apply-identity.sh` | 복제한 VM의 호스트 이름 · netplan(고정 IP, 경로, DNS) · /etc/hosts 를 한 번에 설정 |
| `render-hosts.sh` | /etc/hosts 이름 목록을 PC별로 생성 (`apply-identity.sh`가 내부에서 호출) |
| `gateway-nat-firewall.sh` | gw-a · gw-b 임시 NAT + 방화벽 (자동 해제 안전장치 포함) |
| `netplan/*.tmpl` | 일반 VM · 게이트웨이 netplan 템플릿 |
| `netplan/template-build.yaml.example` | 템플릿을 만드는 동안만 쓰는 예시 |

## 순서
1. **템플릿 VM 만들기** (어댑터 1=host-only, 어댑터 2=NAT 임시). 빌드 동안의 netplan은 `netplan/template-build.yaml.example`을 참고한다.
2. 이 폴더를 템플릿의 `/opt/vm-setup`에 둔다 (PC에서 `scp -r infra/vm-setup 사용자@192.168.56.100:/tmp/` 후 `sudo mv /tmp/vm-setup /opt/`). 그러면 모든 복제본에 들어 있다.
3. `sudo /opt/vm-setup/prepare-template.sh` (화면 확인) → `--apply` → NAT 어댑터 제거 → `poweroff` → 스냅샷.
4. 다른 PC에서도 쓰려면 **.ova로 내보내서 가져온다** (VM은 PC-A · PC-B 두 곳에 나뉘어 있다).
5. 복제 (MAC 주소 새로 생성) 후 VM마다 콘솔에서:
   `sudo /opt/vm-setup/apply-identity.sh mgr1` → 내용 확인 → `--apply` → `sudo netplan try`
6. **gw-a · gw-b 는** 어댑터를 바꾼 뒤(어댑터 1=브리지, 어댑터 2=host-only) 같은 방식으로 `apply-identity.sh gw-a`를 실행하고,
   이어서 `sudo ./gateway-nat-firewall.sh gw-a` (화면 확인) → `--apply` → 다른 창에서 SSH 확인 → `--confirm`.
   haproxy · keepalived 를 올린 뒤에는 `--with-haproxy` 로 다시 실행한다.
7. 통신 확인은 워크북 4번 표를 따른다.

## 알려진 한계
- Ubuntu 26.04에서는 아직 실행해 보지 않았다. 템플릿 VM에서 화면 출력을 먼저 확인하고, `--apply` 뒤 SSH 접속을 확인한다.
- `gateway-nat-firewall.sh`는 임시 규칙이다. 재부팅 뒤 유지(저장)와 Docker 설치 뒤의 `DOCKER-USER` 규칙은 남국의 정식 스크립트에서 한다.
- devops VM은 대상이 아니다 (이미 설치됨). 필요한 경로는 워크북 4번의 항목대로 직접 넣는다.
- 레지스트리 이름이 확정되기 전이라 `common.env`의 `DEVOPS_NAMES`에 후보를 모두 넣었다. 확정되면 쓰지 않는 이름을 지운다.
