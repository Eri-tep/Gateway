# C++23 표준 (CPP23_STANDARDS)

> 구 아키텍처 문서 §6(안티패턴·디스패치 기준·언어 가이드)을 원문 그대로 분리한 정본이다(2026-12-14).
> 구조·계층은 [ARCHITECTURE.md](ARCHITECTURE.md), 안정성·벤치마크 수치는 [EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md](EMBEDDED_STABILITY_AND_BENCHMARK_SPECIFICATION.md)가 원본이다.
> 아래 절 번호(§6.1~§6.3)는 구 문서 번호를 유지한다.
> 원문 보존이라 낡은 표기가 남아 있다: `MAX_LOCK_HOLD_MS`·NVS 디바운스 값과 `Task_Ch2Ch3` 명칭은 현행 코드(`System_Config` 상수, `Task_Ch2`/`Task_Ch3`)가 우선한다.

## 6. Architecture Anti-Patterns vs. Modern Standards (C++23 Standards)

### 6.1 Anti-Patterns & Modern Equivalents Matrix

| Domain | Legacy Anti-Pattern (STRICTLY FORBIDDEN) | Modern Standard (C++23 / GW Canonical Standard) | Rationale & Prevention |
|---|---|---|---|
| **Architecture** | **Upward Include ($L_M \rightarrow L_N, M < N$)**: Lower layers referencing higher-layer headers | **Strict Downlink ($L4 \rightarrow L3 \rightarrow L2 \rightarrow L1$)**: L2 possesses 0% knowledge of L3/L4 | Prevents rebuild cascading when higher layers change; completely eliminates cyclic dependencies. |
| **Architecture** | **Middle-Man Pass-Through**: L2/L3 forwarding or wrapping L0 Foundation Soil APIs | **Direct Leaf Access**: All layers ($L1 \sim L4$) directly reference L0 Foundation Soil | Eliminates pointless wrapper boilerplate; maximizes compiler inlining and optimization. |
| **Architecture** | **Extern State Leak**: Sockets, channel mutexes, or queues exposed in headers via `extern` | **100% Information Hiding**: Sealed `static` inside `.cpp`; exposed exclusively via thread-safe read-only Snapshot APIs | Eliminates race conditions; guarantees thread safety and immutability. |
| **Memory / Hot Path** | **Heap in Hot Path**: Dynamic allocation (`new`, `malloc`, dynamic `String`) during packet RX/TX | **100% Zero-Heap**: `std::array`, `std::span`, static ring buffers, `AppendBuf` | Permanently prevents heap fragmentation, panics, and crashes during 24/7/365 continuous operation. |
| **Memory / Hot Path** | **Silent Command Drop**: Silently dropping critical control commands when queues saturate | **Deterministic Drop Semantics**: State/Polling=Drop-Head, VIP/Control=Drop-Tail with synchronous error code | Prevents state desynchronization with SmartThings app; prompts immediate upstream retransmission. |
| **Memory / Hot Path** | **Frequent Flash Write**: Writing directly to NVS Flash upon every runtime state transition | **RTC SRAM Retention + 30s Debounce**: Volatile cache in `RTC_NOINIT_ATTR`, debounced commit on convergence | Preserves SPI Flash endurance and prevents wear-out. |
| **Memory / Hot Path** | **Runtime Table Init**: Calculating/initializing lookup tables (CRC, etc.) at runtime startup | **`consteval` Flash Lookup Tables (C++20/23)**: Compile-time evaluation; placed directly in Flash `.rodata` | Zero boot latency; zero SRAM consumption. |
| **Control Flow** | **Chained `if-else` / `strcasecmp`**: Linear sequential string comparisons | **One-shot Lowercase + `constexpr` Table Dispatch**: Binary search (`std::lower_bound`) over sorted `constexpr` table | Eliminates $O(N)$ string comparison overhead; enables $O(\log N)$ dispatch. |
| **Control Flow** | **Raw Enum Cast**: Excessive `static_cast<uint8_t>(e)` | **`std::to_underlying(e)` (C++23)** | Improves readability and type-safe value conversions. |
| **Control Flow** | **Manual Byte Shift**: `((b[0]<<8)\|b[1])` or non-standard macros | **`std::byteswap()` (C++23) & `if consteval`** | Hardware-accelerated bit manipulation and compile-time evaluation. |
| **Control Flow** | **Dummy Return in Unreachable**: Pointless dummy returns in default labels | **`std::unreachable()` (C++23)** | Suppresses dead code generation and optimizes jump tables by hinting unreachable paths. |
| **Control Flow** | **Ad-hoc Flags & `millis()`**: Scattered `bool` flags and ad-hoc timestamp checks | **Explicit FSM**: Unified explicit state machine transition loops | Eliminates non-deterministic race conditions and state leaks. |
| **Control Flow** | **Out-Param / `esp_err_t` Error Handling**: Raw error codes and mutable pointer arguments | **`std::expected<T, E>` Monadic (C++23)**: 1-byte enum class error type with monadic chaining | Type-safe value/error propagation without C++ exceptions (`-fno-exceptions`). |
| **Control Flow** | **Nested `if` Slot Searches**: Deeply nested `if` / null checks during slot lookups | **`std::optional` Monadic (C++23)**: `.and_then()`, `.transform()`, `.value_or()` | Streamlines control flow and dramatically improves readability. |
| **Concurrency** | **Reentrant Lock Trap**: Invoking socket transmission or external callbacks while holding locks | **Pending Buffer Queue**: Enqueue to pending buffer, release lock, process sequentially in worker loop | Completely eliminates self-deadlocks. |
| **Concurrency** | **Single Mutex Monopoly**: Exclusive mutex for frequent multi-task reads | **`std::shared_mutex` (C++17/23)**: Frequent reads=`shared_lock`, rare writes=`unique_lock` | Eliminates thread contention and maximizes multi-core throughput. |
| **Concurrency** | **Infinite Mutex Wait (`portMAX_DELAY`)**: Indefinite lock waits | **Defensive Timeout**: Enforce `MAX_LOCK_HOLD_MS` (max 50ms) lock acquisition timeout | Prevents system-wide hangs during bus traffic congestion. |
| **Concurrency** | **FreeRTOS Callback Wrapper Struct**: Boilerplate structs/wrappers to pass lambdas | **`static` Lambda / `static operator()` (C++23)**: Zero-overhead stateless lambda conversion to raw function pointers | Direct binding to `TaskFunction_t` without object pointer overhead. |
| **API & Callbacks** | **Intra-Layer Anemic Decoupling**: Modules in the same layer ($L_N \leftrightarrow L_N$) using runtime function pointer hooks | **Direct Compile-Time Binding**: Direct C++ calls to public headers within the same layer | Eliminates indirect branch mispredictions, null-check overhead, and memory bloat. |
| **API & Callbacks** | **Misplaced Event Queue**: Telemetry FreeRTOS queue privatized inside L4 Service causing upward callback traps | **Transport/Foundation Event Bus**: Queue defined in L0/L2; L3 enqueues directly via downward call | Eliminates reverse listeners (`DeviceStateListener`) and `main.cpp` coupling glue. |
| **Concurrency / Hot Path** | **Hot-Path Lock Churn**: Repeated acquire/release cycles of spinlocks/mutexes per packet (`updateResponse` then `markVerified`) | **Single Consolidated Critical Section**: Single unified RAII scoped lock per packet lifecycle | Shaves 30~50 µs off Core 1 peak WCET and prevents cache coherency thrashing. |
| **Concurrency / Hot Path** | **Reader Spinlocks / IRQ Disable**: Using spinlocks (`taskENTER_CRITICAL`) on read-heavy state (`DeviceRepository`, `DeviceRouteRegistry`) | **C++23 RAII Seqlock (`SequenceLock`)**: Lockless sequence validation with acquire-release ordering for readers; writer critical guard | Reduces reader latency from ~191 cyc to ~15 cyc (-37.4% on `Device_FindCopy`); boosts throughput +28.6% (89,768 pkt/s). |
| **Performance / Hot Path** | **Byte-by-Byte Serial Loop**: Processing checksums, CRC, or hex strings byte-by-byte | **Pure SWAR (32-bit Word Parallelism)**: 32-bit chunk XOR, Slice-by-4 Modbus CRC-16, and 32-bit word store hex packing | Accelerates Modbus CRC by 400% (~35 cyc vs ~140 cyc), doubles hex formatting throughput, and consumes 0 B RAM. |
| **Optimization Discipline** | **Cold-Path Premature Optimization**: Speculatively tuning cold paths or short strings (e.g. `fnv1a32_ci_rt`, multi-STX scan on single-vendor sites) | **Targeted Hot-Path Profiling + Idiomatic Standard Libs**: Retain libc assembly `memchr`, `constexpr` tables, standard mutexes on cold paths | Prevents over-engineering; focuses engineering budgets strictly on verified empirical bottlenecks. |
| **Control Flow** | **Repetitive Hot-Loop Null Checks**: Repeatedly checking `if (s_dispatcher.foo)` on every iteration in Core 1 hot loop | **Infallible Boot-Time Contract**: Assert dispatcher validity once at startup; invoke branchless in hot path | Eliminates pipeline branch stalls and reduces WCET in hard real-time tasks. |

---

### 6.2 Decision Matrix: Table-Driven vs. `switch-case` Priority Guidelines

The gateway firmware strictly categorizes branching structures into Table-Driven dispatch vs. `switch-case` based on the nature of the data and control flow.

```
                  [Branching Architecture Decision]
                                  │
              ┌───────────────────┴───────────────────┐
              ▼                                       ▼
    "Is it data mapping or                  "Is it a sequential FSM
 external input dispatch (string/pkt)?"      transition or exhaustive enum check?"
              │                                       │
              ▼                                       ▼
  ★ Priority 1: Table-Driven               ★ Priority 1: switch-case
```

#### 🥇 When to Choose Table-Driven Dispatch (Priority 1)
1. **String-based Command Matching (CLI, JSON-RPC)**:
   - Because C++ does not support `switch` on strings, use **sorted `constexpr` tables + `std::string_view` binary search (`std::lower_bound`)** as the standard.
   - Example: `ConsoleCommandEntry g_cmd_table[] = { {"clear", ...}, {"info", ...} };`
2. **Packet Header / Command Byte Routing (Packet Dispatcher)**:
   - When dispatching protocol command bytes (`0x31`, `0x41`, `0x42`, etc.) to dedicated handler functions:
   - Replace massive `switch` blocks with **function pointer tables (`using PacketHandler = void(*)(span<const uint8_t>);`)**. Adding new commands requires only adding entries to the table without modifying existing dispatch logic (Open-Closed Principle).
3. **Hardware Pin / Multi-Dimensional Configuration Mapping (Configuration Matrix)**:
   - Per-channel GPIOs, UART baud rates, timer intervals, etc. must be defined as data matrices (`constexpr ChannelConfig g_channel_table[NUM_CH]`) rather than branching code.

#### 🥇 When to Choose `switch-case` (Priority 1)
1. **Finite State Machines (FSM State Transitions)**:
   - Communication protocol frame reception stages (`WAIT_HEADER` $\rightarrow$ `READ_LEN` $\rightarrow$ `READ_PAYLOAD` $\rightarrow$ `VERIFY_CRC`).
   - Telnet ANSI escape sequence parser.
   - **Rationale**: Table dispatch introduces stack context passing overhead between lambdas/function pointers, whereas `switch-case` operates directly on local variables, allowing the compiler to generate an optimal single-cycle jump table (`O(1)`).
2. **Exhaustive Compile-Time Enum Validation (Exhaustive Enum Check)**:
   - Enforced via `-Wswitch -Werror=switch` compiler flags to instantly detect unhandled enum cases at **compile time** when new enumerators are added.
3. **Pure Enum-to-String Conversion (Enum to `std::string_view`)**:
   - `[[nodiscard]] constexpr std::string_view getDeviceTypeName(DeviceType type) noexcept`
   - Inlining `switch-case` + `std::unreachable()` is optimal for cache locality and binary size compared to storing string pointer arrays in Flash memory.

> [!NOTE] **[Golden Rule]**:
> - **When binding operations to external input or structuring static data, prioritize Table-Driven dispatch.**
> - **When managing sequential FSM flows or enforcing enum exhaustiveness at compile time, prioritize `switch-case`.**
> - **Inlining complex business logic (tens of lines) inside `case` labels ("God Switch") is strictly forbidden**; always delegate to individual modular handler functions.

---

### 6.3 Modern C++23 Language Features & Implementation Guide (GCC 13.2.0 / ESP-IDF 5.3)

The gateway firmware standardizes on `-std=gnu++23`, `-fno-exceptions`, and `toolchain-xtensa-esp-elf@13.2.0+20240530`.
The following patterns and constraints are validated for safe operation in real-time embedded communication environments.

#### 6.3.1 `std::expected<T, E>` Monadic Error Handling (Standard Replacement for Protocol Parsers)
- **Objective**: Replaces ambiguous `bool` return + out-param pointers or non-standard `esp_err_t`, providing type-safe value/error propagation without C++ exceptions (`-fno-exceptions`).
- **Mandatory Invariants**:
  1. **Error Type Size Constraint**: The error type `E` must strictly be defined as a 1-byte enum class (e.g. `enum class ParseErr : uint8_t`). Using strings or large structs introduces copy overhead and degrades register allocation.
  2. **`-fno-exceptions` Safety**: Calling `ev.value()` aborts immediately via `std::terminate()` / `abort()` because `std::bad_expected_access` cannot be thrown under `-fno-exceptions`.
  3. **Permitted Accessors**: Strictly use `has_value()`, `operator*`, `.error()`, `.value_or()`, and monadic chaining (`.and_then()`, `.transform()`, `.or_else()`).

```cpp
#include <expected>
#include <span>
#include <cstdint>
#include <cstring>
#include <bit>
#include <utility>

enum class ParseErr : uint8_t { TooShort, BadHeader, BadLen, BadChecksum };

struct Frame {
    uint8_t cmd;
    std::span<const uint8_t> payload;
};

constexpr std::expected<Frame, ParseErr> parseFrame(std::span<const uint8_t> raw) noexcept {
    if (raw.size() < 5) return std::unexpected(ParseErr::TooShort);
    if (raw[0] != 0xF7) return std::unexpected(ParseErr::BadHeader);

    uint16_t len_be;
    std::memcpy(&len_be, raw.data() + 2, sizeof(len_be));
    const uint16_t len = (std::endian::native == std::endian::little)
                       ? std::byteswap(len_be) : len_be;

    if (raw.size() < 4u + len) return std::unexpected(ParseErr::BadLen);
    return Frame{ raw[1], raw.subspan(4, len) };
}

// Monadic chaining pipeline (C++23)
auto ev = parseFrame(buf)
            .and_then(validateChecksum) // expected<Frame, ParseErr> -> expected<Frame, ParseErr>
            .transform(toBusEvent);     // Frame -> BusEvent transformation
if (!ev) {
    handleParseError(ev.error());
    return;
}
dispatchBusEvent(*ev);
```

#### 6.3.2 `consteval` Compile-Time Lookup Tables (Enforced Flash `.rodata` Placement)
- **Objective**: Evaluates CRC tables (CRC8, Modbus CRC16) and protocol dispatch tables entirely at compile time instead of iterating in loops during boot, placing them directly into Flash `.rodata`.
- **Benefits**: Zero boot latency; zero runtime SRAM consumption.

```cpp
#include <array>
#include <span>

consteval auto make_crc8_table(uint8_t poly = 0x07) {
    std::array<uint8_t, 256> t{};
    for (unsigned i = 0; i < 256; ++i) {
        uint8_t c = static_cast<uint8_t>(i);
        for (int b = 0; b < 8; ++b) {
            c = (c & 0x80) ? static_cast<uint8_t>((c << 1) ^ poly) : static_cast<uint8_t>(c << 1);
        }
        t[i] = c;
    }
    return t;
}
inline constexpr auto kCrc8Table = make_crc8_table();

constexpr uint8_t calcCrc8(std::span<const uint8_t> data) noexcept {
    uint8_t c = 0;
    for (auto b : data) c = kCrc8Table[c ^ b];
    return c;
}
static_assert(calcCrc8(std::array<uint8_t, 3>{0x01, 0x02, 0x03}) != 0); // Compile-time validation
```

#### 6.3.3 `std::to_underlying` & `std::unreachable` (Enum Optimization)
- **`std::to_underlying(e)`**: Provides clean, type-safe integer conversion when copying enum values into wire buffers without ugly casting macros (`#include <utility>`).
- **`std::unreachable()`**: In exhaustive internal FSM `switch-case` blocks where boundary and header validation is already completed, hints unreachable branches to the compiler (`__builtin_unreachable()`) to generate optimal jump tables.
  - ⚠️ **Critical Caution (UB Warning)**: Never invoke in raw packet parsing stages where input is unverified. Input parsing failures must strictly return safe error results such as `ParseErr`.

```cpp
enum class Cmd : uint8_t { Poll = 0x01, Ack = 0x02, Query = 0x10 };

buf[1] = std::to_underlying(Cmd::Poll);

// Exhaustive internal state handling after external validation
switch (static_cast<Cmd>(buf[1])) {
    case Cmd::Poll:  handlePoll();  break;
    case Cmd::Ack:   handleAck();   break;
    case Cmd::Query: handleQuery(); break;
    default: std::unreachable();    // Compiler jump table optimization hint
}
```

#### 6.3.4 `static` Lambdas & `static operator()` (Zero-Overhead FreeRTOS & Callbacks)
- **Objective**: Leverages C++23 P1169R4 to declare stateless lambdas with `static`, completely eliminating the hidden `this` pointer argument and directly binding to FreeRTOS task entry signatures (`TaskFunction_t` / `void(*)(void*)`) or hardware interrupt callbacks without intermediate wrapper structs.

```cpp
// Direct binding to FreeRTOS task creation without wrapper structs
xTaskCreate([](void* arg) static {
    for (;;) {
        // ...
        vTaskDelay(pdMS_TO_TICKS(10));
    }
}, "Ch1_Master", 4096, nullptr, 19, nullptr);
```

#### 6.3.5 `if consteval` (Dual Compile-Time vs. Hardware-Accelerated Branching)
- **Objective**: Enables unified functions that operate during compile-time constant evaluation (e.g. table generation) while utilizing hardware-accelerated intrinsics (`std::byteswap`, `std::memcpy`) in runtime hot paths.

```cpp
constexpr uint16_t load_be16(const uint8_t* p) noexcept {
    if consteval {
        return static_cast<uint16_t>((p[0] << 8) | p[1]); // Compile-time constant expression path
    } else {
        uint16_t v;
        std::memcpy(&v, p, sizeof(v));                    // Runtime path (alignment-safe HW accelerated)
        return std::byteswap(v);
    }
}
```

#### 6.3.6 `std::optional` Monadic Chaining (Streamlined Slot Queries)
- **Objective**: Composes repository slot lookups, snapshot queries, and state extraction into a clean linear pipeline without deeply nested null checks.

```cpp
std::optional<uint8_t> find_device_slot(uint8_t device_id) noexcept;
std::optional<DeviceSnapshot> get_slot_snapshot(uint8_t slot_idx) noexcept;

const bool is_online = find_device_slot(target_id)
                         .and_then(get_slot_snapshot)
                         .transform([](const auto& snap) { return snap.online; })
                         .value_or(false);
```

#### 6.3.7 `[[assume]]` Attribute (Hot Path Optimization Hints)
- **Objective**: Uses the C++23 `[[assume(expr)]]` attribute (GCC 13) to communicate 4-byte buffer alignment or length constraints to the compiler, unlocking `-ftree-vectorize` SIMD optimization.
- ⚠️ **Caution**: Violating the condition results in undefined behavior (UB); apply strictly to 100% physically guaranteed invariants.

```cpp
void copyAlignedDmaBuffer(uint8_t* dst, const uint8_t* src, size_t len) noexcept {
    [[assume(len % 4 == 0)]];
    [[assume(reinterpret_cast<uintptr_t>(dst) % 4 == 0)]];
    // 32-bit word transfer loop optimized via verified 4-byte alignment
}
```

#### 6.3.8 Toolchain Constraints & Strictly Forbidden Patterns (Compiler & Embedded Invariants)

1. **GCC 14+ Exclusives Strictly Forbidden (Current Toolchain: GCC 13.2.0)**:
   - ❌ `Deducing this` (`this auto&& self` syntax)
   - ❌ `<print>`, `std::print`, `std::println`
   - ❌ `std::flat_map`, `std::flat_set`
   - ❌ `std::mdspan`, `std::generator`, `import std`
2. **Binary / Flash Memory Bloat Prohibitions**:
   - ❌ `<iostream>`: Bloats binary by tens of kilobytes. Strictly prohibited.
   - ❌ `<format>` / `std::format`: Excessive template instantiation bloats Flash. Maintain L0 `AppendBuf` and `snprintf`.
3. **Hot Path Memory Safety (Pillar 3 Zero-Heap Alignment)**:
   - ❌ `std::string`: Forbidden in RX/TX hot paths (`Task_Ch1`, `Task_Ch2Ch3`, `RS485_CH`). Strictly use **`std::string_view`** (including `contains`, `starts_with`).
   - ❌ `std::move_only_function` / `std::function`: May invoke dynamic heap allocation (`new`) when capturing state beyond Small Buffer Optimization (SBO). Strictly use **raw C function pointers (`void(*)(span<const uint8_t>)`)** in hot paths.
4. **IRAM / ISR Safety**:
   - When calling `constexpr` functions from inside `IRAM_ATTR` ISR contexts, enforce inline expansion using `[[gnu::always_inline]]` to avoid Flash cache miss panics.



