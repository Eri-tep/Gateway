#include <unity.h>
#include "L3_Protocol/Private/Wallpad_Engine.h"

#include <array>
#include <span>

namespace TestFakes {
void setWallpadProfile(uint8_t idx) noexcept;
}

static void setupHyundaiProfile() {
  ProfileRepository::init();
  VendorProfileDescriptor hyundai{};
  std::snprintf(hyundai.key, sizeof(hyundai.key), "hyundai");
  std::snprintf(hyundai.name, sizeof(hyundai.name), "Hyundai HT");
  hyundai.stx = 0xF7;
  hyundai.etx = 0xEE;
  hyundai.min_len = 3;
  hyundai.max_len = 32;
  hyundai.cs_algo = ChecksumAlgo::XOR_NO_STX;
  hyundai.opcode_offset = 4;
  hyundai.query_op = 0x01;
  hyundai.ctrl_op = 0x02;
  hyundai.ack_op = 0x04;
  hyundai.dev_id_offset = 3;
  hyundai.sub1_offset = 5;
  hyundai.sub2_offset = 6;
  hyundai.gw_addr_offset = 2;
  hyundai.gw_addr = 0x01;
  hyundai.learned_query_len = 11;
  hyundai.len_offset = 1;
  hyundai.has_len_field = 1;
  TEST_ASSERT_TRUE(ProfileRepository::saveCustomProfile(1, hyundai));
  TEST_ASSERT_TRUE(ProfileRepository::setActiveProfileIndex(1));
  Wallpad_InvalidateProfileCache();
}

static void test_hyundai_frame_validation_and_classification() {
  setupHyundaiProfile();

  auto &eng = Universal_GetEngine();

  // Valid Hyundai HT Query: F7 0B 01 19 01 40 11 00 00 CS EE
  std::array<uint8_t, 11> qry = {0xF7, 0x0B, 0x01, 0x19, 0x01, 0x40,
                                 0x11, 0x00, 0x00, 0x00, 0xEE};
  const uint16_t cs_q = eng.calculateChecksum(qry.data(), qry.size());
  TEST_ASSERT_NOT_EQUAL(kChecksumInvalid, cs_q);
  qry[9] = static_cast<uint8_t>(cs_q & 0xFF);

  TEST_ASSERT_TRUE(eng.validatePacket(qry));
  TEST_ASSERT_TRUE(eng.isQueryPacket(qry));
  TEST_ASSERT_TRUE(eng.isAckPacket(qry));
  TEST_ASSERT_FALSE(eng.isControlPacket(qry));

  uint8_t dev_id = 0, sub1 = 0, sub2 = 0;
  TEST_ASSERT_TRUE(eng.extractDeviceKey(qry, dev_id, sub1, sub2));
  TEST_ASSERT_EQUAL_HEX8(0x19, dev_id);
  TEST_ASSERT_EQUAL_HEX8(0x40, sub1);
  TEST_ASSERT_EQUAL_HEX8(0x11, sub2);

  // Corrupted checksum must return ChecksumMismatch
  auto bad = qry;
  bad[9] ^= 0x01;
  const auto res = eng.validateFrame(bad);
  TEST_ASSERT_FALSE(res.has_value());
  TEST_ASSERT_EQUAL_UINT8(
      static_cast<uint8_t>(UniversalProtocolEngine::FrameValidationError::ChecksumMismatch),
      static_cast<uint8_t>(res.error()));

  // Stream extraction with leading noise
  std::array<uint8_t, 14> stream = {0xAA, 0x55, 0x00};
  for (size_t i = 0; i < qry.size(); ++i)
    stream[3 + i] = qry[i];
  const int extracted = eng.extractPacketLength(stream.data(), stream.size(), 3);
  TEST_ASSERT_EQUAL_INT(11, extracted);
}

static void test_hyundai_ack_and_build_query() {
  setupHyundaiProfile();
  auto &eng = Universal_GetEngine();

  StaticPacket built{};
  TEST_ASSERT_TRUE(eng.buildQueryPacket(0x19, 0x40, 0x11, built));
  TEST_ASSERT_EQUAL_UINT8(11, built.length);
  TEST_ASSERT_EQUAL_HEX8(0xF7, built.data[0]);
  TEST_ASSERT_EQUAL_HEX8(0xEE, built.data[10]);

  const std::span<const uint8_t> built_span(built.data.data(), built.length);
  TEST_ASSERT_TRUE(eng.validatePacket(built_span));
  TEST_ASSERT_TRUE(eng.isQueryPacket(built_span));
}

void run_wallpad_parser_tests() {
  RUN_TEST(test_hyundai_frame_validation_and_classification);
  RUN_TEST(test_hyundai_ack_and_build_query);
}
