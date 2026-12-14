# AGENTS.md

M5Stack AtomS3 Lite RS-485/TCP 게이트웨이 펌웨어(C++23) + SmartThings Edge LAN 드라이버(Lua 5.3, `Gateway-edge-driver/`).
상세 규칙·문서 라우터는 [docs/AGENT_INSTRUCTIONS.md](docs/AGENT_INSTRUCTIONS.md) 참조. docs/는 통째로 읽지 말고 grep으로 목차 확인 후 필요한 절만 읽을 것.
(GEMINI.md는 중복 로딩 해소를 위해 제거됨. 이 파일이 정본이다.)

## 핵심 규칙
- 코드 수정 전 구현 계획을 제시하고 승인받는다. 대상 파일이 모호하면 추측하지 말고 확인한다.
- 자동 배포 금지: drivers:install, channels:assign, ESP32 OTA 플래시는 명시 지시 없이는 하지 않는다.
- 자동 커밋: 작업 단위 완료 시 변경 내용을 커밋하고 푸시한다. 작업 시작 전 최신 커밋을 pull한다. 비밀 검사는 커밋 전 필수. 커밋 버전은 0.0.1 단위로 올리고(0.0.9 다음은 0.1.0), 커밋 메시지는 v1.0.2 수정내용 형식으로 쓴다.
- 검증 경계: 펌웨어 `~/.platformio/penv/bin/pio run`(0 error/warning). Edge 드라이버는 `Gateway-edge-driver/` 변경 시에만 `smartthings edge:drivers:package`, 미변경 시 패키징 금지.
- 핫패스(RX/TX)에 힙 할당(new/malloc/동적 String) 금지. Lua cosock에서 블로킹 루프·sleep 금지.
- 아키텍처: L4→L3→L2→L1 인접 호출만, 상위 계층 include 금지, L0 기반은 전역 참조 허용, extern 상태 노출 금지. 상세는 docs/AGENT_INSTRUCTIONS.md §2.17, 구조는 docs/ARCHITECTURE.md.
- 디바이스 클래스 분기는 테이블 디스패치(HANDLERS[cls]) 사용, if-else 체인·strcasecmp 금지.
- 계획 승인 뒤 관련 없는 탐색 금지. 혼란·불일치 시 도구 호출을 멈추고 보고한다. 요청 없는 리뷰·감사 반복 금지, 빌드 확인 후 턴 종료.
- CLI는 비대화형 플래그 필수. 계획 전 핀포인트 탐색 최대 4회, 원인 찾으면 탐색 중단.
- 비밀값 커밋 금지, 커밋 전 비밀 검사.
