// ============================================================================
// Host-PC (NATIVE_TEST) Link-Time Fakes for L0/L2/L3 External Dependencies
// ============================================================================

#include "L0_Foundation/System_Buffer.h"
#include "L0_Foundation/System_Config.h"
#include "L0_Foundation/System_Platform.h"
#include "L2_Transport/Bridge_CH.h"
#include "L3_Protocol/Private/Fcu_Engine.h"
#include "L3_Protocol/Private/Routing_Engine.h"
#include "L3_Protocol/Private/Wallpad_Engine.h"
#include "L3_Protocol/Private/Wallpad_Learning.h"
#include "L3_Protocol/Public/Protocol_Device.h"
#include "L3_Protocol/Public/Protocol_Facade.h"

#include <cstring>

// ── Test-Controllable Fake State ──
static uint8_t s_fake_wallpad_profile = 1; // Default: 1 (Hyundai HT)
static bool s_fake_has_online_devices = false;

namespace TestFakes {
void setWallpadProfile(uint8_t idx) noexcept { s_fake_wallpad_profile = idx; }
void setHasOnlineDevices(bool v) noexcept { s_fake_has_online_devices = v; }
} // namespace TestFakes

// ── L0 Foundation Stubs ──
void Supervisor::noteWaitBegin(SemaphoreHandle_t) {}
void Supervisor::noteWaitEnd() {}

uint8_t Config_GetWallpadProfile() noexcept { return s_fake_wallpad_profile; }
const RuntimeConfig &Config_Get() noexcept {
  static RuntimeConfig cfg{};
  return cfg;
}
const RuntimeTimingConfig &TimingConfig_Get() noexcept {
  static RuntimeTimingConfig tc{};
  return tc;
}

void System_TraceMessage(const char *) noexcept {}
void System_TracePacket(uint8_t, bool, TraceType, const StaticPacket &) noexcept {}
void System_SetNvsBusy(bool) noexcept {}
void System_RecordCh1Poll() noexcept {}
void System_RecordCh1Vip() noexcept {}
void System_RecordCh1Normal() noexcept {}
void System_RecordCh1Stale() noexcept {}
void System_RecordCh5Tx() noexcept {}
void System_RecordCh5Rx(uint8_t) noexcept {}
void System_RecordCh5Timeout(uint8_t) noexcept {}
void System_RecordCh5InvalidFrame(uint8_t) noexcept {}
void System_RecordLatency(uint32_t) noexcept {}
void System_NotifyCacheReady() noexcept {}
bool System_IsOtaInProgress() noexcept { return false; }
bool Config_SetWallpadProfile(uint8_t p) noexcept {
  s_fake_wallpad_profile = p;
  return true;
}
bool Config_SaveWallpadProfile() noexcept { return true; }

SystemNvs::~SystemNvs() noexcept = default;
bool SystemNvs::begin(const char *, bool) noexcept { return false; }
void SystemNvs::end() noexcept {}
bool SystemNvs::clear() noexcept { return true; }
bool SystemNvs::remove(const char *) noexcept { return true; }
bool SystemNvs::isKey(const char *) noexcept { return false; }
NvsValueType SystemNvs::getType(const char *) noexcept {
  return static_cast<NvsValueType>(0);
}
size_t SystemNvs::putChar(const char *, int8_t) noexcept { return 1; }
size_t SystemNvs::putUChar(const char *, uint8_t) noexcept { return 1; }
size_t SystemNvs::putShort(const char *, int16_t) noexcept { return 2; }
size_t SystemNvs::putUShort(const char *, uint16_t) noexcept { return 2; }
size_t SystemNvs::putLong(const char *, int32_t) noexcept { return 4; }
size_t SystemNvs::putULong(const char *, uint32_t) noexcept { return 4; }
size_t SystemNvs::putUInt(const char *, uint32_t) noexcept { return 4; }
size_t SystemNvs::putBool(const char *, bool) noexcept { return 1; }
size_t SystemNvs::putString(const char *, const char *v) noexcept { return v ? std::strlen(v) : 0; }
size_t SystemNvs::putBytes(const char *, const void *, size_t len) noexcept { return len; }
int8_t SystemNvs::getChar(const char *, int8_t def) noexcept { return def; }
uint8_t SystemNvs::getUChar(const char *, uint8_t def) noexcept { return def; }
int16_t SystemNvs::getShort(const char *, int16_t def) noexcept { return def; }
uint16_t SystemNvs::getUShort(const char *, uint16_t def) noexcept { return def; }
int32_t SystemNvs::getLong(const char *, int32_t def) noexcept { return def; }
uint32_t SystemNvs::getULong(const char *, uint32_t def) noexcept { return def; }
uint32_t SystemNvs::getUInt(const char *, uint32_t def) noexcept { return def; }
bool SystemNvs::getBool(const char *, bool def) noexcept { return def; }
size_t SystemNvs::getString(const char *, char *out, size_t max_len) noexcept {
  if (out && max_len > 0)
    out[0] = '\0';
  return 0;
}
size_t SystemNvs::getBytesLength(const char *) noexcept { return 0; }
size_t SystemNvs::getBytes(const char *, void *, size_t) noexcept { return 0; }

// ── L2 Transport Stubs ──
bool Bridge_SendFcuSlot(uint8_t, std::span<const uint8_t>) { return true; }
bool Bridge_SendRaw(uint8_t, const uint8_t *, size_t) noexcept { return true; }
bool Bridge_IsSlotOnline(uint8_t) noexcept { return true; }
void Bridge_RecordSlotRx(uint8_t) noexcept {}
void Bridge_RecordSlotTimeout(uint8_t) noexcept {}
void Bridge_RecordSlotCrcError(uint8_t) noexcept {}
bool RS485_SendCh1Control(const StaticPacket &, uint32_t) { return true; }
bool RS485_EnqueueCh1Query(const StaticPacket &) { return true; }

// ── L3 Device / Facade / Routing Stubs ──
size_t Device_GetOnlineCount() noexcept { return s_fake_has_online_devices ? 2 : 0; }
bool Device_FindCopy(uint8_t, uint8_t, uint8_t, DeviceStateEntry &) noexcept {
  return false;
}
void Device_ProcessBusPacket(StaticPacket &) noexcept {}
void Device_SyncFcuState(uint8_t, uint8_t, uint8_t, bool, const uint8_t *, size_t) noexcept {}
void Device_NotifyFcuState(uint8_t, bool, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t) noexcept {}
void Device_UpdateFcuSlot(uint8_t, const Fcu::Snapshot &, bool) noexcept {}
void Router_RecordRoute(uint8_t, int8_t, uint8_t, uint8_t, uint8_t) noexcept {}
void ProtocolDiag_PollingRegisterOrTouch(uint8_t, uint8_t, uint8_t, uint8_t, const uint8_t *, size_t) noexcept {}
void Protocol_NotifyWallpadState(uint8_t, uint8_t, uint8_t, const DecodedDeviceState &) noexcept {}
void Protocol_NotifyFcuState(uint8_t, const Fcu::Snapshot &) noexcept {}

bool Wallpad_IsControlPending() noexcept { return false; }
