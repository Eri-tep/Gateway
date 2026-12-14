# Gateway 아키텍처

> 실코드 구조 기준 슬림 정본(2026-12-14 대조). 구 아키텍처·명세 통합 문서는 절별 이관(말미 §10) 후 삭제됐다.
> C++23 언어 표준·안티패턴은 [CPP23_STANDARDS.md](CPP23_STANDARDS.md), 프로토콜 원본은 월패드·FCU 명세 2종,
> 안정성·벤치마크 원본은 [EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md](EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md),
> 규칙 원문은 [AGENT_INSTRUCTIONS.md](AGENT_INSTRUCTIONS.md) §2다.

## 1. 개요

M5Stack AtomS3 Lite(ESP32-S3FN8, 240MHz 듀얼코어, 320KB SRAM, 8MB Flash) 게이트웨이 펌웨어와 SmartThings Edge LAN 드라이버(Lua, `Gateway-edge-driver/`)로 구성된다.
월패드 RS-485 버스와 FCU Modbus 버스를 중계하고, TCP 관리 채널(JSON-RPC)과 Telnet CLI를 제공한다.
툴체인: Arduino-ESP32 Core v3.1.x(framework-arduinoespressif32 3.1.3) / ESP-IDF v5.3.2 / xtensa-esp-elf-gcc 13.2.0, C++23(`-std=gnu++23`), 예외 비활성(`-fno-exceptions`).
env 원본은 `platformio.ini`(usb·ota·benchmark·native), 파티션은 `partitions.csv`(coredump 파티션 포함).

## 2. 계층 (4+1)

| 계층 | 위치 | 역할 |
|---|---|---|
| L0 Foundation | `include/src/L0_Foundation/` | 버퍼·설정·플랫폼 계약·Supervisor·Seqlock. 전 계층 참조 허용, 상위 의존 없음 |
| L1 HAL | `L1_HAL/` | UART·Wi-Fi·OTA·진단 드라이버(각각 물리 드라이버 건강·이중 파티션 OTA·NVS/RTC 재부팅 로그·Wi-Fi 재연결 FSM·하드웨어 텔레메트리) |
| L2 Transport | `L2_Transport/` | `RS485_CH`(시리얼 채널), `TCP_CH`(소켓), `Bridge_CH`(EW11 브리지 채널). 프로토콜 상태를 모르는 순수 전송 잎(leaf) |
| L3 Protocol | `L3_Protocol/Public/` + `Private/` | Public: `Protocol_Device`(상태 저장소 SSOT), `Protocol_Facade`(외부 진입점), `Protocol_Types`. Private: 월패드 엔진·파서·폴링·자동탐색·제어 레지스터, FCU 엔진, 라우팅. Private 헤더는 외부 계층 include 금지 |
| L4 Services | `L4_Services/` | `CLI_Service`+`Cli/`(Telnet 명령), `Mgmt_Service`+`Mgmt/`(JSON-RPC·텔레메트리), `Benchmark_Harness` |

실재 파일 기준 트리 요지(전수는 코드가 원본):
- L0: `Supervisor`, `System_Buffer`, `System_Config`, `System_Platform`, `Seqlock.h`, `ThreadSafety.h`
- L3 Private: `Fcu_Engine`, `Routing_Engine`, `Wallpad_AutoProbe`, `Wallpad_ControlReg`, `Wallpad_Engine`, `Wallpad_Parser`, `Wallpad_Polling`, 헤더 `Wallpad_Learning.h`·`Protocol_Checksum.h` (학습 구현 파일 위치는 미확인)

### 2.1 구속 불변 규칙 (구 §0.3.1 이관)

1. **Shell-Core**: L4→L3 진입은 L3 Public(`Protocol_Device`·`Protocol_Facade`)만, L3→L2 진출은 `Protocol_Facade`+`Routing_Engine` 단일 경로. L3 Private 헤더를 L4·L2가 include 금지.
2. **상위 의존·계층 건너뛰기 금지**: 상위 계층 include 금지, 런타임 호출 L4→L3→L2→L1 인접만(L3→L1, L4→L2 금지). 수신은 상향 콜백 훅이 아닌 스레드 안전 채널 큐의 top-down pull/pop.
3. **미들맨·의미 누수 금지**: L3 스케줄러 판단(예: stale 폴링)은 L3 안에 두고 L2에 파라미터로 넘기지 않으며, L3 수렴 처리가 L1 하드웨어 메트릭(`g_pkt_stats` 등)을 지우지 않는다.
4. **L0 DIP**: 횡단 플랫폼 관심사(Task WDT·OTA·재부팅 로그·CPU/온도·트래픽 카운터·트레이스 싱크·종료 훅·Wi-Fi 계약)는 L0 `System_Platform.h`의 `System_*` 추상 계약으로 선언, L1에서 구현, L4가 직접 소비. L0에 상위 도메인 훅(프로토콜 수렴 플래그 등) 금지, L3에 L1 HAL include·미들맨 래퍼 금지. 재학습 요청은 L4→L3 Public facade(`ProtocolDiag_RequestRelearn()`), L2는 주입된 DI 콜백(`onTakeRelearnRequest`·`onCheckConvergence`·`onBuildPoll`)으로 폴링. 금지된 L3 미들맨 래퍼 예: `ProtocolDiag_GetSystemSnapshot`·`ProtocolDiag_TaskWdtFeed`·`ProtocolDiag_StartHttpOta`.
5. **프레이밍 소유권**: `FramingTracker` 등 프레이밍 엔진은 소속 도메인(도어폰 CH4는 월패드 엔진) 안에 봉인.
6. **CLI/UART0 분리**: `CLI_Service`는 L4 Telnet 네트워크 스트림(TCP 23) 전용, UART0 시리얼 콘솔과 다중화 금지. UART0는 CH1 RS-485 전용.
7. **헤드리스 안전**: 코어덤프(`CONFIG_ESP_COREDUMP_ENABLE_TO_FLASH=1`, 384KB 파티션)를 Flash에 남겨 Telnet `coredump` 명령으로 사후 검사, 부팅 초기 로그가 UART0 핀으로 새지 않게 RS-485 드라이버 초기화 전 출력 억제(silent boot).
8. **태스크는 실행 워커**: FreeRTOS 태스크가 계층 정의가 아니며 인접 동기 호출(L3→L2→L1)을 실행. L2는 버퍼·UART만 아는 순수 I/O 잎.
9. **백프레셔**: 상태·폴링 큐는 Drop-Head(최신 유지), VIP·제어 큐는 Drop-Tail+동기 오류 보고. 상세는 안정성 문서 P11.
10. **Flash 수명·RTC 보존**: 동적 폴링 캐시·탐색 매트릭스는 RTC SRAM(`RTC_NOINIT_ATTR`)에 보존, NVS 커밋은 디바운스 후 수렴(`SYS_EVT_CACHE_READY`)·명시 종료 시에만. 시스템 상태(크래시 단계·rescue·롤백)는 파일 정적 변수로 봉인하고 L0 계약으로만 노출, `extern` 금지.
11. **핫패스 결정성**: 힙 할당 0, 직접 싱글턴 접근(`Universal_GetEngine()`), 패킷 수명 내 단일 임계구역(락 churn 금지). WCET 예산·실측은 안정성 문서 P10이 원본.
12. **API·콜백 분류**: 하향 명령은 정적 점프 테이블(`kRpcDispatchTable`·`SubCmdDef`, constexpr FNV-1a 32비트 해시로 O(1) 디스패치), 플랫폼 수명주기 훅은 `SystemLifecycleEvent` 옵저버(WDT 급전은 정적 링크/인라인), L2→L3 역전은 무vtable SPI 구조체(`RS485_PacketDispatcher`·`ReactorParticipant`, 브리지는 `BridgeSlotDriver[MAX_SLOTS]`로 정규화)+부팅 시 1회 검증(infallible, 핫루프 nullptr 검사 금지), 같은 계층끼리는 직접 컴파일타임 호출(런타임 훅 금지), L3→L4 상향 상태는 L0/L2 정적 큐로 비동기 격리.
13. **RLBC**: 락 보유 중 콜백 호출 금지 — 스냅샷 → 락 해제 → 콜백/큐 투입. 핫패스 콜백(Core 1)은 noexcept·10µs 미만·힙/블로킹/소켓 금지, 콜드 옵저버(Core 0)는 비동기 큐 소비.

기계 검사는 `scripts/check_architecture.py`와 빌드 전 AST 가드(`scripts/ast_guard/`, `platformio.ini` extra_scripts).

## 3. 진입점과 태스크

진입점 `src/main.cpp`의 `setup()`이 단계별로 부팅한다: 크래시 루프 확인 → 동기화 프리미티브 → 설정·상태 복원 → Supervisor → 서브시스템·하드웨어 초기화 → 핫패스 예열 → 태스크 시작 → Wi-Fi·OTA. `loop()`는 비어 있다.

태스크 6개(정적 스택·TCB, 코어 고정, Supervisor 등록, rescue 모드에서 일부 우회):
| 태스크 | 코어 | 역할 |
|---|---|---|
| `Task_Ch1` (CH#1_Devs) | 1 | 주 RS-485 버스 |
| `Task_Ch2` (CH#2_WP#1) | 1 | 월패드 #1 에뮬레이션 |
| `Task_Ch3` (CH#3_WP#2) | 1 | 월패드 #2 에뮬레이션 |
| `Task_Ch4` (CH#4_Door) | 1 | 도어폰 버스 |
| `Network` (TcpReactor) | 0 | TCP 소켓·브리지·관리 채널 |
| `Telnet_CLI` | 0 | Telnet 진단 콘솔 |

우선순위·스택 크기 원본은 `System_Config`의 `Config::Task`와 main.cpp 디스크립터 표다(구 문서의 우선순위 표는 이관하지 않고 코드가 원본).
런타임 원칙: Task WDT 리셋 0 유지, 실시간 루프 힙 할당 금지, SmartThings 실시간 푸시는 검증된 `LOCKED` 기기 상태 변화만.

### 3.1 Hot/Warm/Cold 경로 (구 §1.3 이관; WCET·백분위 측정 원본은 안정성 문서 P10)

| 경로 | 지연 예산 | 범위 | 핵심 규칙 |
|---|---|---|---|
| Hot | ≤10µs | UART ISR, RS-485 슬롯 타이밍 | wait-free SPSC 링+Direct Task Notification(FreeRTOS 큐 150~300cyc 대비 15~30cyc), 임계구역 ≤2µs, 힙·포맷 I/O·부동소수·vtable 금지, IRAM/DRAM 상주, `alignas(64)` false sharing 방지, `[[likely]]`·branchless, FIFO/DMA |
| Warm | 1~50ms | L3 디스패치, FSM, TCP I/O | 상태 병합·델타만 발행, 300~500ms 스로틀, Drop-Oldest 텔레메트리/VIP 큐 분리, 유한 타임아웃(`portMAX_DELAY` 금지), 우선순위 상속 뮤텍스, 협력 양보, CRC 오류 시 드롭·재동기, 원자 메트릭 |
| Cold | 100ms~초 | CLI, NVS, Wi-Fi/OTA, 진단 | Flash 쓰기는 버스 유휴로 연기, 최저 우선순위, A/B 원자 커밋+CRC·공장 기본값 폴백, 입력 검증, 청크+양보로 TWDT 보호, 지수 백오프(최대 60s), RAII·정적 스크래치 재사용 |

우선순위 계층: ISR > Hot(P18~19) > Warm(P5~10) > Cold(P2) (실제 값은 `Config::Task`가 원본). 동기화는 Hot=wait-free SPSC/Direct Notify, Warm=우선순위 상속 뮤텍스·정적 큐, Cold=EventGroup·유한 지연·블로킹 I/O. WDT 전략은 Hot=인터럽트 마스크 ≤2µs, Warm=유한 타임아웃·양보, Cold=청크 분할·명시 급전. 흐름은 HW FIFO→ISR(IRAM)→Hot 태스크→(제로카피 슬롯) Warm FSM/상태 표→TCP 브리지, Cold는 지연 이벤트·메트릭으로 분리돼 설정 스냅샷만 읽기 전용으로 되돌린다.

## 4. 채널과 프로토콜

| 채널 | 인터페이스 | 포트/핀 | 역할 |
|---|---|---|---|
| CH1 | UART0 RS-485 | TX 2, RX 1(main.cpp 지정) | 하위기기(조명·온도조절기·팬) 주 버스 마스터(UART0 전용, 콘솔 다중화 금지) |
| CH2 | UART1 RS-485 | RX 5, TX 6(main.cpp 지정) | 메인 월패드 브리지(가상 슬레이브, 즉시 ACK) |
| CH3 | UART2 RS-485 | RX 7, TX 8(main.cpp 지정) | 서브 월패드 브리지(가상 슬레이브, 즉시 ACK) |
| CH4 | SoftwareSerial | RX 38, TX 39 | 도어폰 버스(호출 감지·문 열기) |
| CH5 | TCP 클라이언트 | 8898, 8891~8894 | EW11 멀티허브 브리지(엘리베이터·FCU) |
| CH6 | TCP 서버 | 8900 | SmartThings 전용 JSON-RPC |
| CLI | TCP 서버 | 23 | Telnet 관리·진단(가상 네트워크 스트림 전용) |

포트 상수 원본은 `System_Config`의 `Config::TCP`다. 월패드 프레임·슬롯·도어폰 FSM은 [HYUNDAI_WALLPAD_PROTOCOL_SPECIFICATION.md](HYUNDAI_WALLPAD_PROTOCOL_SPECIFICATION.md), FCU 레지스터·CRC는 [AP_FCU_PROTOCOL_SPECIFICATION.md](AP_FCU_PROTOCOL_SPECIFICATION.md)가 원본이다. 아키텍처 문서에 프로토콜 표를 중복하지 않는다.

## 5. 동시성·락 위계 (구 §3 이관)

1. **스핀락·임계구역**(`portMUX_TYPE`): 수십 µs 미만, 내부에서 I/O·할당·NVS·블로킹 금지. 고속 비동기 타이머(`BurstTxFsm`)는 격리된 스핀락으로 보호. 금지 목록 원본은 안정성 문서 P6.
2. **뮤텍스**: TCP 송신·공유 버퍼 동기화, 획득 타임아웃은 `Config::Timing::MAX_LOCK_HOLD_MS` 상한(값은 코드가 원본). 수신 콜백·파서 안에서 락 보유 상태로 소켓 송신 금지 — `pending_cmd_buf`에 넣고 메인 루프에서 순차 디스패치(자기 데드락 방지).
3. **Seqlock**: 읽기 빈번·쓰기 드문 공유 표(`DeviceRepository`·`DeviceRouteRegistry`·`ControlTemplate_NormSub1`)는 `L0_Foundation/Seqlock.h`의 `SequenceLock`+`CriticalSeqWriterGuard`. 리더는 IRQ 비활성 없는 원자 시퀀스 검증, 실측 이득은 안정성 문서·CPP23 §6.1 참조.
4. **읽기/쓰기 공유 상태**: 전역 설정(`g_config`)처럼 읽기 빈번·쓰기 드문 경우 `std::shared_mutex`.
5. **NVS 디바운스·RTC 보존**: §2.1-10과 동일(`WARM_CACHE_NVS_DEBOUNCE_MS` 상수, 값은 코드가 원본).

## 6. 설계 원칙과 마일스톤 (구 §4·§5 이관)

7대 원칙 중 안정성 문서 12기둥과 겹치는 부분(제로힙·백프레셔=P2/P11, 데드락·스핀락 격리=P6, 타이밍 결정성=P10)은 안정성 문서가 원본이고, 아래는 그 외 고유 내용이다.

1. **도메인 격리·SRP**: 파일·클래스·네임스페이스는 한 계층만. 소켓 전송·프레이밍·코덱·비즈니스 로직을 한 함수에 섞지 않고 내부 네임스페이스(`ModbusRtu`·`Ew11Manager`·`Fcu`)로 분리.
2. **FSM 우선**: 흩어진 `bool` 플래그+`millis()` 비교 대신 명시적 enum FSM(예: Telnet ANSI 파서, FCU 5단계 루프).
3. **제로힙·제로카피**: 고정 프레임(`std::array`·`StaticPacket`), 뷰(`std::span`·`std::string_view`), 정적 링(`history[8][64]` 등), `AppendBuf`. 정적 RAM 다이어트와 캐시 지역성 유지(구 실측: 55.6%→48.7%, 159.7KB, 12B 메타데이터 추출).
4. **파이프라인 통일·테이블 디스패치**: 반복 절차는 템플릿 파이프라인으로, 분기는 constexpr 표로. 문자열은 1회 소문자화 후 정렬 표 디스패치, 다중 속성 세터는 `executeRegisterWrite()` 같은 통합 디스패처로. SWAR 32비트 병렬 처리(`Fmt::FormatHex` 빠른 hex 포맷, Slice-by-4 Modbus CRC-16, 체크섬)는 핫/웜 경로 표준.
5. **하드웨어 방어 타이밍**: 리팩토링이 프로토콜 동작을 바꾸지 않는다. 버스 유휴 간격(50ms 가드), 2단계 전원 시퀀싱, 플랩 모터 원점 보정 등 물리 타이밍을 ms 단위로 보존.
6. **데드락 없는 동시성**: 락 획득은 단방향, ISR·타이머에서 블로킹 뮤텍스 금지, 소켓 응답은 stop-and-wait 큐로 격리.
7. **낙관적 동기화·관측성**: 디스패치 즉시 `g_device_repo`에 상태 반영(앱 응답 100ms 미만) 후 물리 ACK로 확정. 모든 RX/TX/DROP를 원자 카운터(`g_pkt_stats`)와 무할당 CLI 트레이서(`g_telnet_tracer`)로 계측.

마일스톤(구 §5, 역사 기록, 구 표준 v4.2.0/Firmware v2.2.1 시점): L4 CLI/Mgmt 분리(ANSI FSM·8슬롯 히스토리·8900 JSON-RPC, 제로힙 CLI), L3 Public/Private 분리(span 코덱·48슬롯 동적 폴링 매트릭스·자동 탐색), L2 순수 전송 잎(IP 화이트리스트·제로카피 브리지), L1 HAL 4드라이버 정보 은닉(원자 메트릭), L0 기반 잎. 구 정량 결과: L3 CRC 오류·드롭 0, L4 제로힙 CLI·데드락 0. 구 표의 낡은 모듈명(`Protocol_Router.cpp`·`Wallpad_Learning.cpp`)은 실재 파일 기준 §2 트리로 대체했다.

언어 차원의 금지 패턴·디스패치 선택 기준·C++23 기능 가이드는 [CPP23_STANDARDS.md](CPP23_STANDARDS.md) §6.1~§6.3이 원본이다.

## 7. Edge 드라이버

`Gateway-edge-driver/src/`: `init.lua`(드라이버 등록·수명주기), `command_handlers.lua`, `gateway_client.lua`, `telemetry_handler.lua`. `profiles/` 11개, `capabilities/`·`presentations/` 정의 파일.
cosock 협력 멀티태스킹, 블로킹 금지, 클래스 분기는 테이블 디스패치. 구조·배포 절차는 [SMARTTHINGS_EDGE_DRIVER_GUIDE.md](SMARTTHINGS_EDGE_DRIVER_GUIDE.md).

## 8. 빌드·검증·배포

- 펌웨어: `pio run`(기본 env usb) 0 error/warning. 벤치마크 env와 native 테스트 env가 따로 있다.
- native 테스트: `test/test_protocol/`(자동탐색·FCU 엔진·월패드 파서) + `test/mocks/`·`test/fakes/`. native 빌드는 프로토콜 일부 파일만 컴파일한다(`platformio.ini` build_src_filter).
- 아키텍처 검사: `scripts/check_architecture.py`, 빌드 전 AST 가드, 빌드 후 `scripts/post_build.py`.
- CI: `.github/workflows/build_ota.yml`이 main/master/beta/Beta 브랜치와 v* 태그에서 빌드해 릴리스 자산을 발행한다. 기기 OTA·Edge 배포는 명시 지시 시에만.

## 9. 미확인

- `Wallpad_Learning.h`의 구현 파일, Edge 가이드 6카드 UI와 profiles 대응, `bin/firmware.bin`의 배포 경로 사용 여부.

## 10. 구 문서 절별 이관 체크표

| 구 절 | 이관처 | 방식 |
|---|---|---|
| §0 계층 토폴로지·파일 트리 | 이 파일 §2 | 실재 파일 기준 요약(낡은 트리 폐기) |
| §0.3.1 구속 불변 규칙 14항 | 이 파일 §2.1 | 13항으로 통합 요약 이관(구 3·4항 합침) |
| §0.4 툴체인 | 이 파일 §1 | 이관 |
| §1.1 런타임 원칙, §1.2 태스크 표 | 이 파일 §3 | 이관, 우선순위는 코드 원본으로 |
| §1.3 Hot/Warm/Cold | 이 파일 §3.1 | 표·우선순위·흐름 이관(mermaid 도식은 글로 대체), WCET는 안정성 P10 |
| §2 채널·포트 매핑 | 이 파일 §4 | 이관, 포트 상수는 코드 대조 |
| §3 동시성·락 위계 | 이 파일 §5 + 안정성 P6 | 이관, 상수 값은 코드 원본으로 |
| §4 7대 원칙 | 이 파일 §6 + 안정성 12기둥 | 고유 내용 이관, 겹침은 링크 |
| §5 마일스톤 | 이 파일 §6 말미 | 역사 기록으로 요약, 낡은 모듈명 정정 |
| §6.1 안티패턴 표, §6.2 디스패치 기준 | [CPP23_STANDARDS.md](CPP23_STANDARDS.md) §6.1~§6.2 | 원문 분리 |
| §6.3 C++23 언어 가이드 | [CPP23_STANDARDS.md](CPP23_STANDARDS.md) §6.3 | 원문 분리 |
