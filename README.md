# Gateway

M5Stack AtomS3 Lite(ESP32-S3) RS-485/TCP 게이트웨이 펌웨어(C++23, PlatformIO)와 SmartThings Edge LAN 드라이버(Lua, `Gateway-edge-driver/`)를 함께 관리하는 저장소다.
현대 월패드 RS-485 버스와 AP FCU(Modbus-RTU)를 게이트웨이가 중계하고, SmartThings에서는 Edge 드라이버가 LAN으로 게이트웨이에 붙는다.

## 구성

```
src/main.cpp          # 진입점: 부팅 단계, FreeRTOS 태스크 6개 정적 생성, Supervisor 등록
include/, src/
├── L0_Foundation/    # 기반(버퍼·설정·플랫폼 계약·Supervisor)
├── L1_HAL/           # UART·Wi-Fi·OTA·진단 드라이버
├── L2_Transport/     # RS485_CH·TCP_CH·Bridge_CH 채널
├── L3_Protocol/      # Public(Protocol_Device·Facade) / Private(월패드·FCU 엔진)
└── L4_Services/      # CLI(Telnet)·Mgmt(JSON-RPC)·Benchmark
Gateway-edge-driver/  # SmartThings Edge 드라이버 (src/*.lua, profiles, capabilities)
docs/                 # 아키텍처·프로토콜 명세·안정성/벤치마크·Edge 가이드
scripts/              # 아키텍처 검사(check_architecture.py), AST 가드, post_build
test/                 # native 단위 테스트 (test_protocol, mocks, fakes)
```

계층 규칙은 L4→L3→L2→L1 인접 호출만, 상위 계층 include 금지, L0은 전역 기반이다. 상세는 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), 규칙 원문은 [docs/AGENT_INSTRUCTIONS.md](docs/AGENT_INSTRUCTIONS.md) §2.

## 빌드·검증

```bash
# 펌웨어 (기본 env: m5stack-atoms3-usb)
pio run
# 벤치마크 빌드 / native 테스트
pio run -e m5stack-atoms3-benchmark
pio test -e native
# 아키텍처 규칙 검사
python3 scripts/check_architecture.py
```

Edge 드라이버 패키징은 `Gateway-edge-driver/`를 바꾼 경우에만 한다.

```bash
smartthings edge:drivers:package Gateway-edge-driver --channel="<CHANNEL_ID>" --hub="<HUB_ID>"
```

배포(OTA 플래시, drivers:install, channels:assign)는 명시 지시 없이는 하지 않는다. GitHub Actions(`.github/workflows/build_ota.yml`)가 main/master/beta/Beta 브랜치와 v* 태그 푸시 시 펌웨어를 빌드해 릴리스로 발행한다.

## 설정과 비밀값

Wi-Fi·OTA·Telnet 등 비밀값은 로컬 전용 설정 파일이나 환경 변수로 주입하는 것이 원칙이다. 저장소에 평문으로 있는 값은 이관·회전 대상이다.

## 문서

| 문서 | 내용 |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 계층·태스크·채널·검증 구조 |
| [docs/CPP23_STANDARDS.md](docs/CPP23_STANDARDS.md) | C++23 언어 표준·안티패턴·디스패치 기준 |
| [docs/HYUNDAI_WALLPAD_PROTOCOL_SPECIFICATION.md](docs/HYUNDAI_WALLPAD_PROTOCOL_SPECIFICATION.md) | 월패드 RS-485 프로토콜 |
| [docs/AP_FCU_PROTOCOL_SPECIFICATION.md](docs/AP_FCU_PROTOCOL_SPECIFICATION.md) | FCU Modbus 프로토콜 |
| [docs/EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md](docs/EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md) | 안정성 원칙·벤치마크 |
| [docs/SMARTTHINGS_EDGE_DRIVER_GUIDE.md](docs/SMARTTHINGS_EDGE_DRIVER_GUIDE.md) | Edge 드라이버 구조·배포 |
| [AGENTS.md](AGENTS.md) | 에이전트 핵심 규칙 |
