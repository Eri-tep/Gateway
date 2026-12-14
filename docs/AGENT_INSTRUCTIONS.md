# GW Gateway & Edge Driver — Agent Instructions

Integrated project: **M5Stack AtomS3 Lite RS-485/TCP Gateway Firmware (C++23 / GCC 13.2.0)** & **SmartThings Edge LAN Driver (Lua 5.3)**.
구 `AGENT_WORKFLOW_GUIDELINES.md`의 절차는 §4로 합쳤다. 허브·채널 식별자는 이 파일에 적지 않고 로컬 메모에서 가져온다.

---

## 0. 도구 호출 전 확인
1. **계획 승인**: 코드 수정 전에 구현 계획을 제시하고 승인을 받는다.
2. **배포 금지**: `drivers:install`, `channels:assign`, ESP32 OTA 플래시는 명시 지시 없이는 하지 않는다. 검증은 `package`까지만.
3. **검증 범위**: 펌웨어 `pio run`, Edge는 `Gateway-edge-driver/` 변경 시에만 `edge:drivers:package`(미변경 시 패키징 금지).
4. **대상 확인**: 대상 파일이 모호하면 추측하지 말고 정확한 경로를 확인한다.

## 1. 문서 라우터 (필요한 절만 읽기: 먼저 `grep -n`으로 목차를 보고 해당 부분만)

| 주제 | 문서 | 언제 |
|---|---|---|
| 아키텍처·태스크·채널·계층 | [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) | 구조·의존 방향·태스크 토폴로지 |
| 월패드 프로토콜 | [`docs/HYUNDAI_WALLPAD_PROTOCOL_SPECIFICATION.md`](HYUNDAI_WALLPAD_PROTOCOL_SPECIFICATION.md) | RS-485 프레임·슬롯·도어폰 FSM |
| FCU 프로토콜 | [`docs/AP_FCU_PROTOCOL_SPECIFICATION.md`](AP_FCU_PROTOCOL_SPECIFICATION.md) | Modbus-RTU 프레임·레지스터·CRC-16 |
| 안정성·벤치마크 | [`docs/EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md`](EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md) | 핫패스 측정·WDT·12기둥 |
| Edge 드라이버 | [`docs/SMARTTHINGS_EDGE_DRIVER_GUIDE.md`](SMARTTHINGS_EDGE_DRIVER_GUIDE.md) | Lua 코드·profiles·cosock |
| C++23 언어 표준 | [`docs/CPP23_STANDARDS.md`](CPP23_STANDARDS.md) | 언어 기능·금지 패턴·디스패치 기준(§6.1~§6.3) |

## 2. 핵심 불변 규칙 (금지)
1. 자동 배포 금지(§0.2). 2. 승인 없는 코드 수정 금지. 3. `git commit`·`git push` 금지(지시 시 예외).
4. 핫패스(RX/TX: `Task_Ch1`, `Task_Ch2`, `Task_Ch3`) 힙 할당(`new`/`malloc`/동적 `String`) 금지.
5. Lua cosock 블로킹 루프·sleep 금지.
6. 큰 파일(500줄 초과) 분할은 JSON 페이로드가 아닌 스트림 파이프라인(`sed`/`head`/`tail`)으로.
7. 요청 없는 리뷰·감사 반복 금지. 빌드 확인 후 턴 종료.
8. 디바이스 클래스 분기는 테이블 디스패치(`HANDLERS[cls]`), if-else 체인·`strcasecmp` 금지.
9. Edge 미변경 시 패키징 금지.
10. 원인·대상 확인 후 탐색 중단. 재귀·추측 탐색 금지.
11. CLI는 비대화형 플래그 필수(대화형 프롬프트에서 멈추지 않게).
12. 계획 승인 뒤 관련 없는 탐색 금지. 줄 번호·에러 위치 확인만 허용.
13. 계획 전 핀포인트 탐색 최대 4회.
14. 모호한 대상 지칭은 추측하지 말고 경로를 확인한다.
15. 전체 덮어쓰기 전 줄 단위 비교. 기호·줄 수는 `wc -l`·`rg -n`으로 확인한 뒤에만 말한다.
16. 혼란·불일치 시 도구 호출을 멈추고 보고한다.
17. **계층 불변(4+1)**: 상위 계층 include 금지, 런타임 호출은 L4→L3→L2→L1 인접만, L0 기반(`System_Buffer.h`, `System_Config.h`, `System_Platform.h`)은 전역 참조 허용(미들맨 래퍼 금지), `extern` 상태 노출 금지(스냅샷 API만).

## 3. 절차·경계
1. 계획 제시 → 승인 → 수정 → 검증 → 보고 후 종료. 배포하지 않는다.
2. 검증: 펌웨어 `~/.platformio/penv/bin/pio run`(0 error/warning), Edge는 변경 시에만 `smartthings edge:drivers:package Gateway-edge-driver`.
3. 배포 지시가 있을 때만 허브·채널 식별자를 명시한다. 값은 로컬 메모에서 가져오며 이 파일에 적지 않는다.
4. 300줄 넘는 파일은 목차 먼저, 기호 위치는 `rg -n "<symbol>" src/ include/` 한 번으로.
5. 테이블 디스패치·FSM: 타이머 재예약 전 기존 타이머 취소.
6. 헤더·모듈 경계 변경 시 상위 include 0건과 4+1 계층 준수를 확인한다(`scripts/check_architecture.py`).

## 4. 작업 절차 (구 AGENT_WORKFLOW_GUIDELINES 합본)
1. **목차 먼저**: 300줄 넘는 파일은 함수·클래스·네임스페이스 정의를 `grep -n`으로 한 번에 뽑고, 필요한 구간만 읽는다. 구간을 이어 붙여 읽지 않는다.
2. **기호 인덱스 한 번에**: 헤더·시그니처 변경 전 `rg -n "<symbol>" src/ include/`로 정의와 호출처를 모두 찾는다.
3. **IWYU 사전 매핑**: 공용 헤더에서 include를 빼기 전 `rg -l "<symbol>" src/`로 직접 쓰는 파일을 찾아 명시 include를 먼저 넣는다.
4. **대량 코드 이동은 스트림으로**: 수백 줄을 옮길 때는 `sed -n 'a,bp'` 파이프라인으로 바이트 그대로 옮긴다. 파일명은 실재하는 경로를 쓴다.
5. **체크리스트**: 파일 크기 확인 → 영향 범위 인덱스 → 헤더 제거 시 사전 매핑 → 대량 이동은 스트림 → Edge 변경 여부로 패키징 여부 결정.
