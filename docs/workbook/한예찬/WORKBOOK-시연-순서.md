# 시연 순서 워크북 (발표용)

2026-12-17 에 처음부터 끝까지 리허설로 한 번 돌려 본 순서다. 명령은 그대로 붙여 넣으면 된다.
실행하는 곳은 줄마다 **[mgr1]** · **[mgr2]** · **[node0]** · **[data3]** · **[PC]** · **[웹]** 으로 적었다.

| # | 시연 | 걸린 시간 (리허설) |
|---|---|---|
| 1 | Swarm 내리기 (백업 → `stack rm` → app1 끄기) | 약 5분 |
| 2 | Single(node0) `compose up` → `down` → 끄기 | `up` 28초, healthy 까지 1~2분 |
| 3 | Swarm 다시 띄우기 | 2~3분 |
| 4 | 모니터링: API 서비스 죽이기 → Slack 알림 → 버튼으로 조치 | 약 1분 |
| 5 | CI/CD: 수정 → PR → CI → 머지 → 릴리스 태그 → 롤링 업데이트 → 롤백 | CI 를 기다리는 시간이 대부분 |
| 6 | mgr1 장애 → Leader 자동 전환 | 약 2분 |

**순서를 지킬 것.** 6번(mgr1 끄기)은 반드시 4·5번 다음에 한다. mgr1 이 꺼져 있으면 아래 두 가지가 안 된다.
- `socket-proxy` 가 Pending 이 된다. 이것은 manager 에만 뜰 수 있는데 mgr2·3 는 drain 이다. 그러면 Slack 조치 버튼이 동작하지 않는다.
- CI 자동 배포가 실패한다. 배포는 mgr1(.241)에 SSH 로 붙는다.

---

## 0. 시작 전 확인

| 확인 | 명령 / 기준 |
|---|---|
| 지금 켜진 환경 | Swarm (node0 꺼짐). node0 와 app1 은 IP(.244)가 같아 **동시에 켜지 않는다** |
| Swarm 이미지 태그 | backend `1.0.6` · frontend `1.0.3` · ai-monitor `1.1.10` · 나머지 `1.0.0` |
| node0 이미지 태그 | backend `1.0.1` · frontend `1.0.2` · ai-monitor `1.0.13` (Swarm 보다 옛 버전, 화면이 조금 다를 수 있다) |
| 시연용 수정 | PC 브랜치 `hahnka/frontend/NW2-xx-search-placeholder-2` 에 검색창 문구 수정이 **커밋 전 상태로** 있다 (`어떤 게임을 찾으세요?` → `찾는 게임을 입력하세요`) |
| 릴리스 번호 | **`frontend/1.0.5`** 를 쓴다. 1.0.4 는 리허설에서 썼다. Harbor 의 `X.Y.Z` 는 불변이라 같은 번호를 다시 쓸 수 없다 |
| Gitea 로그인 | PC 에서 `git pull` 이 되는지 미리 확인 |
| 시각 | mgr1 cron 이 job 을 띄우는 `:20`(steam-players) · `:50`(backend-alerts) 와 00/06/12/18시 `:05`·`:30` 은 1번·6번에서 피한다 |

---

## 1. Swarm 내리기

**[mgr1]** 상태 확인
```bash
cd /opt/game-nuri/repo/deploy
docker node ls                     # 9대 Ready
docker stack services gamenuri     # 모두 n/n (0/0 은 cron 이 띄우는 job 이라 정상)
```

**[mgr1]** 마지막 백업 (선택. 1~2분)
```bash
sudo ./targets/run-job.sh swarm backup; echo "exit=$?"
```
- 잠금 폴더가 root 전용이라 **`sudo` 가 꼭 필요하다** (없으면 `backup.lock: Permission denied`).
- 성공해도 아무것도 출력하지 않는다. job 이 끝나면 레플리카가 0 으로 돌아가면서 task 도 지워져서 `docker service logs` 도 비어 있다. 그래서 결과는 파일로 확인한다.

**[data3]** 백업 확인
```bash
sudo ls -l /srv/gamenuri/backup/
sudo cat /srv/gamenuri/backup/.last-success | xargs -I{} date -d @{}     # 방금 시각
sudo cat /srv/gamenuri/backup/$(date -u +%F)/SNAPSHOT_AT                 # UTC 시각
```

**[mgr1]** 스택 내리기
```bash
docker stack rm gamenuri
docker stack ps gamenuri            # "nothing found in stack" 이 나올 때까지
docker network ls | grep gamenuri   # 아무것도 안 나오면 끝
```
- secret 은 `external` 이고 볼륨과 `/DATA` 도 남는다. 데이터는 지워지지 않는다.

**[app1]**
```bash
sudo poweroff
```

---

## 2. Single(node0) — compose up / down

node0 VM 을 켠 뒤 실행한다.

**[node0]** 띄우기
```bash
cd ~/game-nuri/deploy/targets
docker compose --project-name gamenuri-compose --env-file ../.env.compose -f compose.generated.yml up -d
```
- `WARN ... mode is not supported outside Swarm mode`, `WARN volume ... left untouched` 는 무시한다. 뒤의 것은 12/16 바인드 마운트로 옮기고 남은 옛 볼륨이다. **지우지 않는다.**
- `down` 으로 내린 컨테이너는 부팅해도 저절로 뜨지 않는다. 그래서 `up -d` 가 꼭 필요하다. `post-deploy.sh` 는 다시 돌리지 않아도 된다.

**[node0]** 확인 (1~2분 뒤. 바로 하면 ES 가 `health: starting`)
```bash
C="docker compose -p gamenuri-compose --env-file ../.env.compose -f compose.generated.yml"
$C ps --format 'table {{.Service}}\t{{.Status}}' | grep -E 'starting|unhealthy|Restarting|Exit'   # 비어 있어야
B=http://192.168.0.244:8081/api
curl -s -o /dev/null -w '%{http_code}\n' $B/health                              # 200
curl -s -o /dev/null -w '%{http_code}\n' $B/games/popular                       # 200
curl -s -o /dev/null -w '%{http_code}\n' https://gamenuri.store/api/health      # 200 (haproxy 입구)
docker ps                                                                       # 컨테이너 49개
```
- node0 은 자기 DB 를 쓴다. 오늘 Swarm 이 모은 데이터는 없으니, 최신 가격 시각이 어제여도 정상이다.

**[node0]** 내리기 · 끄기
```bash
docker compose --project-name gamenuri-compose --env-file ../.env.compose -f compose.generated.yml down   # -v 붙이지 않는다
docker ps            # 비어 있어야
sudo poweroff
```

---

## 3. Swarm 다시 띄우기

app1 VM 을 켠다.

**[mgr1]**
```bash
docker node ls       # app1 이 Ready 가 될 때까지 기다린다 (Down 인 채 배포하면 무상태 서비스가 app2 에 몰린다)
cd /opt/game-nuri/repo/deploy
BACKEND_TAG=1.0.6 FRONTEND_TAG=1.0.3 AI_MONITOR_TAG=1.1.10 TARGET_V2=1 ./deploy.sh 1.0.0
```
- `docker stack deploy` 를 직접 쓰지 않는다. 중첩 기본값을 못 읽기 때문에 반드시 `deploy.sh` 로 한다.
- 처음에 출력되는 `이미지 태그:` 목록이 위 태그와 같은지 본다.
- 이미지마다 태그가 다르니 **이미지별 태그를 꼭 붙인다.** `./deploy.sh 1.0.0` 만 하면 옛 버전이 뜰 수 있다.

**[mgr1]** 확인 (2~3분 뒤)
```bash
docker stack services gamenuri --format '{{.Name}} {{.Replicas}}' | awk '{split($2,a,"/"); if (a[1]!=a[2]) print}'   # 비어 있어야
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.0.244:8080/api/health   # 200
curl -s -o /dev/null -w '%{http_code}\n' https://gamenuri.store/api/health      # 200
```
- 배포 직후에는 ES · `*-svc` · frontend 가 `0/n` 으로 보인다. 2~3분 뒤 다시 본다.
- 재배포 직후 2~3분은 경보가 정리되는 중일 수 있다. 4번은 **5분쯤 지나서** 시작한다.

---

## 4. 모니터링 — API 서비스 종료 → Slack 알림 → 조치

`price-svc` 를 쓰는 이유는 세 가지다. 경보 `BackendServiceDown` 이 `for: 15s` 라 빨리 뜬다. 이 경보에는 **재실행** 버튼이 기본으로 붙는다. 다른 화면은 계속 동작하니 장애 격리도 같이 보여 줄 수 있다.

**[mgr1]** 장애 내기
```bash
docker service scale gamenuri_price-svc=0
```

**[PC 또는 mgr1]** 영향 (장애 격리)
```bash
curl -s -o /dev/null -w 'price  %{http_code}\n' https://gamenuri.store/api/games/1877/prices   # 502/503
curl -s -o /dev/null -w 'games  %{http_code}\n' https://gamenuri.store/api/games/popular        # 200
```
브라우저에서는 목록과 상세는 나오고 가격만 비는 것을 보여 준다.

**[Slack]** 30초~1분 안에 🔴 `BackendServiceDown — price-svc 정상 task 0개` 가 온다. AI 분석(원인 · 영향 · 조치)과 **재실행** 체크박스가 같이 붙어 있다.
→ 체크 → **[선택한 조치 실행]** → 확인 창. 이 버튼은 `SLACK_ACTION_USERS` 에 등록된 계정만 누를 수 있다.
→ 스레드에 실행 결과가 나오고 버튼이 사라진다. 복구되면 resolved 알림과 📝 장애 보고서가 붙는다.

**[mgr1]** 복구 확인
```bash
docker service ls --filter name=gamenuri_price-svc                                       # 2/2
curl -s -o /dev/null -w '%{http_code}\n' https://gamenuri.store/api/games/1877/prices    # 200
```
- 버튼이 안 되면 손으로 복구한다: `docker service scale gamenuri_price-svc=2`. 원인은 `docker service logs --since 5m gamenuri_ai-monitor | tail -30` 에서 본다.

---

## 5. CI/CD — 수정부터 롤백까지

**PR 생성과 push 는 발표자가 직접 한다.** 브랜치는 미리 push 하지 않는다. push 하면 Gitea 에 "새 풀 리퀘스트" 배너가 먼저 생겨 버린다.
`git push origin HEAD:refs/for/main` 도 쓰지 않는다. 이 방법은 PR 을 자동으로 만들어서, 웹에서 PR 을 만드는 장면을 보여 줄 수 없다.

**[PC]** 커밋 · push
```powershell
git switch hahnka/frontend/NW2-xx-search-placeholder-2
git status                                   # Header.jsx 만 빨간색
git diff                                     # 어떤 게임을 찾으세요? → 찾는 게임을 입력하세요
git add frontend/src/components/Header.jsx   # 커밋에 넣을 파일 고르기 (스테이징)
git commit -m "[frontend] 검색창 안내 문구 수정 (NW2-xx)"
git push -u origin hahnka/frontend/NW2-xx-search-placeholder-2
```
push 하면 터미널에 `Create a new pull request for ...` 링크가 나온다.

**[웹]** PR
1. 저장소 첫 화면의 노란 배너에서 **새 풀 리퀘스트** 를 누른다 (또는 터미널의 링크). `main` ← `hahnka/frontend/NW2-xx-search-placeholder-2`
2. PR 화면에서 CI 가 도는 것을 보여 준다. 리허설에서는 17개 검사가 모두 success 였다. build 9개 중 실제로 빌드하는 것은 frontend 뿐이다.
3. **다른 팀원 계정으로 승인한다.** 자기 PR 은 자기가 승인할 수 없다.
4. **Create merge commit** 으로 머지한다.
5. main CI 가 끝나 초록이 될 때까지 기다린다. 이때 frontend `sha-<7자>` 가 Harbor 에 올라간다. **이걸 기다리지 않고 태그를 push 하면 승격할 이미지가 없어서 다시 빌드한다.**

**[PC]** 릴리스 태그
```powershell
git switch main
git pull --rebase origin main
git log --oneline -1          # 방금 머지한 커밋인지 확인
git tag frontend/1.0.5
git push origin frontend/1.0.5
```

**[웹]** Actions → `release.yml` 이 돈다: 승격(`sha-` → `1.0.5`) → Trivy → `deploy` job 이 켜진 환경(Swarm)을 감지해 배포한다.

**[mgr1]** 롤링 업데이트 보여 주기
```bash
watch -n1 "docker service ps gamenuri_frontend --format '{{.Name}} {{.Image}} {{.CurrentState}}' | head -6"
```
frontend 2개가 하나씩 바뀐다. 브라우저를 강력 새로고침(Ctrl+F5)하면 검색창에 `찾는 게임을 입력하세요` 가 보인다.

**[mgr1]** 롤백
```bash
sudo gamenuri-auto-deploy frontend 1.0.3
```
- 끝나면 `배포 완료 … 1.0.5 → 1.0.3` 이 나온다. Ctrl+F5 하면 `게임 검색 (예: 엘든, 발더스)` 로 돌아가 있다.
- `docker service rollback gamenuri_frontend` 로도 화면은 돌아간다. 하지만 그러면 서버 env 파일의 `FRONTEND_TAG` 가 1.0.5 로 남아서, 다음 `deploy.sh` 때 1.0.5 가 다시 뜬다. 두 명령을 다 보여 줄 거면 **마지막은 `gamenuri-auto-deploy`** 로 끝낸다.

**[PC]** 화면 대신 번들로 확인하기 (선택)
```bash
H=$(curl -sk https://gamenuri.store/); for js in $(echo "$H" | grep -o '/assets/[^"]*\.js'); do curl -sk "https://gamenuri.store$js" | grep -o '찾는 게임을 입력하세요\|게임 검색 (예: 엘든, 발더스)' | sort -u; done
```

---

## 6. mgr1 장애 → Leader 자동 전환

매니저 3대 중 1대가 죽어도 과반(2/3)이 남는다. 그래서 몇 초 안에 mgr2 나 mgr3 이 새 Leader 가 된다. 사람이 할 일은 없다.

**[mgr1]**
```bash
docker node ls          # mgr1 = Leader, mgr2·3 = Reachable
sudo poweroff           # 또는 VirtualBox "전원 끄기" (더 실감 남)
```

**[mgr2]** 10초쯤 뒤
```bash
docker node ls                                       # mgr1 = Unreachable, mgr2(또는 mgr3) = Leader
docker service ls | awk '$4 !~ /^0\/0/' | head -20   # 서비스는 그대로 n/n
docker service ps gamenuri_socket-proxy | head -3    # Pending "no suitable node" — manager 전용이라 설계상 그렇다
```
- 전환 직후 다른 노드들이 잠깐 `Unknown` 으로 보인다. 새 Leader 가 하트비트를 다시 모으는 중이라 그렇고, 몇 초 뒤 `Ready` 가 된다. 이 동안에도 서비스는 n/n 이다.

**[PC]** 사용자 서비스는 계속 된다
```powershell
curl.exe -sk -o NUL -w "%{http_code}`n" https://gamenuri.store/api/health    # 200
```

**mgr1 VM 을 다시 켠다 → [mgr2]**
```bash
docker node ls                                       # mgr1 = Ready / Reachable. Leader 는 mgr2 가 그대로
docker service ps gamenuri_socket-proxy | head -3    # Running (mgr1). 직전에 Rejected 한 줄은 다시 붙는 순간이라 그렇다
```

**[mgr1]** 끊긴 job 이 없는지
```bash
docker service ls --format '{{.Name}} {{.Replicas}}' | grep -E 'collector|backup|alerts'   # 모두 0/0
# 1/1 · 0/1 이 남아 있으면: docker service scale --detach=true gamenuri_<이름>=0
```

**설명할 것**
- Raft 과반: 매니저 3대 = 1대 장애까지 견딘다. 2대가 죽으면 컨테이너는 계속 돌지만 배포 · 스케일 같은 관리 명령은 멈춘다.
- Leader 는 **원래 노드로 돌아가지 않는다.** Docker 에는 Leader 를 넘기는 명령이 없다. 매니저는 셋 다 같은 권한이라, 어느 매니저에서 명령해도 Leader 에게 전달된다. 그래서 mgr1 의 cron(`run-job.sh`)과 CI 자동 배포(mgr1 SSH)는 mgr1 이 Leader 가 아니어도 그대로 동작한다.
- 굳이 되돌리려면 지금 Leader(mgr2)에서 `sudo systemctl restart docker` 를 한다. 다시 선거가 열리지만 mgr1 이 된다는 보장은 없어서 권하지 않는다.

---

## 시연 중 팀원 커밋

- **문서만 바꾼 PR · 머지는 Swarm 화면에 영향이 없다.** 이미지를 만들지 않고, 자동 배포는 릴리스 태그에서만 일어난다 (main 머지는 배포하지 않는다).
- **CI 대기열은 영향을 받는다.** 러너가 하나이고 `capacity: 2` 라서 동시에 2개 job 만 돈다. 시연하는 동안 다른 PR 의 CI 가 돌면, 시연 PR 의 CI 가 그만큼 늦게 시작한다. **5번을 하는 동안에는 PR 을 올리거나 머지하지 말아 달라고** 팀에 미리 말해 둔다.
- 5번에서 frontend 를 머지한 뒤 태그를 붙이기 전에 다른 머지가 끼어들면, main 의 맨 위 커밋이 그 머지가 된다. 거기에 태그를 붙이면 frontend `sha-` 가 없어서 릴리스가 frontend 를 다시 빌드한다. 결과는 같지만 몇 분 더 걸린다.

## 리허설 기록 (2026-12-17)

| 단계 | 결과 |
|---|---|
| 1 | 백업 `SNAPSHOT_AT 2026-12-17T08:23:57Z` (data3) → `stack rm` → app1 끔 |
| 2 | 49개 Up, `:8081/api/health` · `/games/popular` · `https://gamenuri.store/api/health` 200 → `down` → 끔 |
| 3 | 태그가 내리기 전과 같음, n/n, API 200 |
| 4 | price-svc 0 → Slack 경보 → 버튼으로 재실행 → 2/2, 가격 API 200 |
| 5 | PR #229 CI 17개 success → 머지 `a3b5efe` → main CI 16개 success → `frontend/1.0.4` 자동 배포(번들에 새 문구 확인) → `gamenuri-auto-deploy frontend 1.0.3` 로 롤백(번들에 옛 문구 확인) |
| 6 | mgr1 끔 → mgr2 Leader, 서비스 n/n, socket-proxy Pending → mgr1 켬 → Reachable, socket-proxy Running, job 10개 0/0 |

- 리허설 때문에 main 에는 `어떤 게임을 찾으세요?` 가 머지되어 있다. 화면(1.0.3)은 옛 문구다. 본 시연이 끝나면 main 은 `찾는 게임을 입력하세요`, 화면은 1.0.3 이 된다. main 과 화면을 맞출지는 시연 뒤에 정한다.
