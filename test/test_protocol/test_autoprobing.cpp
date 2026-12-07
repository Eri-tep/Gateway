#include <unity.h>
#include "L3_Protocol/Private/Wallpad_Learning.h"

#include <array>
#include <cstring>

namespace TestFakes {
void setHasOnlineDevices(bool v) noexcept;
}

static StaticPacket makeHyundaiFrame(uint8_t dev, uint8_t op, uint8_t sub1,
                                     uint8_t sub2, uint8_t payload) {
  StaticPacket p{};
  p.channel_id = 2;
  p.length = 11;
  p.data = {0xF7, 0x0B, 0x01, dev, op, sub1, sub2, 0x00, payload, 0x00, 0xEE};
  uint8_t cs = 0;
  for (size_t i = 1; i < 9; ++i)
    cs ^= p.data[i];
  p.data[9] = cs;
  return p;
}

static void test_autoprobing_matrix_inference_hyundai() {
  auto &eng = AutoProbe_GetEngine();
  auto &reg = Polling_GetRegistry();

  eng.reset();
  reg.clear();
  TestFakes::setHasOnlineDevices(true);

  // Insufficient targets (<2) -> must safely return false
  TEST_ASSERT_FALSE(eng.analyzeCacheMatrix());

  // Feed 3 distinct Hyundai-like Query/ACK pairs into PollingTargetRegistry
  struct PairSpec {
    uint8_t dev;
    uint8_t sub1;
    uint8_t sub2;
    uint8_t state;
  };
  const PairSpec specs[] = {
      {0x19, 0x40, 0x11, 0x01},
      {0x1E, 0x40, 0x11, 0x00},
      {0x1B, 0x43, 0x11, 0x02},
  };

  for (const auto &s : specs) {
    const StaticPacket q = makeHyundaiFrame(s.dev, 0x01, s.sub1, s.sub2, 0x00);
    const StaticPacket a = makeHyundaiFrame(s.dev, 0x04, s.sub1, s.sub2, s.state);
    const std::span<const uint8_t> q_span(q.data.data(), q.length);
    const std::span<const uint8_t> a_span(a.data.data(), a.length);
    reg.registerOrTouch(2, s.dev, s.sub1, s.sub2, q_span);
    reg.updateResponse(q_span, a_span);
  }

  TEST_ASSERT_TRUE(eng.analyzeCacheMatrix());
  const AutoProbeDescriptor desc = eng.getDescriptor();
  TEST_ASSERT_TRUE(desc.opcodes_locked);
  TEST_ASSERT_EQUAL_UINT8(4, desc.opcode_offset);
  TEST_ASSERT_EQUAL_HEX8(0x01, desc.query_opcode);
  TEST_ASSERT_EQUAL_HEX8(0x04, desc.ack_opcode);
  TEST_ASSERT_TRUE(desc.has_len_field);
  TEST_ASSERT_EQUAL_UINT8(1, desc.len_offset);
  TEST_ASSERT_TRUE(desc.offsets_locked);
}

void run_autoprobing_tests() {
  RUN_TEST(test_autoprobing_matrix_inference_hyundai);
}
