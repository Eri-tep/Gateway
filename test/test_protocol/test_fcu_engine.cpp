#include <unity.h>
#include "L3_Protocol/Private/Fcu_Engine.h"

#include <array>
#include <span>

static void test_modbus_crc16_golden_vectors() {
  // Query: 01 03 00 00 00 07 -> CRC 04 08 (LE: 0x0804)
  const std::array<uint8_t, 6> qry = {0x01, 0x03, 0x00, 0x00, 0x00, 0x07};
  TEST_ASSERT_EQUAL_HEX16(0x0804, ModbusRtu::calcCrc16(qry));

  // Verify precomputed constants match calcCrc16
  const uint16_t qry_crc =
      ModbusRtu::calcCrc16(std::span<const uint8_t>(ModbusRtu::kQueryPkt.data(), 6));
  TEST_ASSERT_EQUAL_UINT8(ModbusRtu::kQueryPkt[6], static_cast<uint8_t>(qry_crc & 0xFF));
  TEST_ASSERT_EQUAL_UINT8(ModbusRtu::kQueryPkt[7], static_cast<uint8_t>(qry_crc >> 8));

  const uint16_t off_crc =
      ModbusRtu::calcCrc16(std::span<const uint8_t>(ModbusRtu::kPowerOffPkt.data(), 6));
  TEST_ASSERT_EQUAL_UINT8(ModbusRtu::kPowerOffPkt[6], static_cast<uint8_t>(off_crc & 0xFF));
  TEST_ASSERT_EQUAL_UINT8(ModbusRtu::kPowerOffPkt[7], static_cast<uint8_t>(off_crc >> 8));
}

static void test_modbus_build_packets() {
  const auto single = ModbusRtu::buildWriteSingle(0x0004, 24);
  TEST_ASSERT_EQUAL_UINT8(0x01, single[0]);
  TEST_ASSERT_EQUAL_UINT8(0x06, single[1]);
  TEST_ASSERT_EQUAL_UINT8(0x00, single[2]);
  TEST_ASSERT_EQUAL_UINT8(0x04, single[3]);
  TEST_ASSERT_EQUAL_UINT8(0x00, single[4]);
  TEST_ASSERT_EQUAL_UINT8(24, single[5]);
  const uint16_t crc_s = ModbusRtu::calcCrc16(std::span<const uint8_t>(single.data(), 6));
  TEST_ASSERT_EQUAL_UINT8(static_cast<uint8_t>(crc_s & 0xFF), single[6]);
  TEST_ASSERT_EQUAL_UINT8(static_cast<uint8_t>(crc_s >> 8), single[7]);

  const auto multi = ModbusRtu::buildWriteMultiplePowerOn(
      static_cast<uint16_t>(Fcu::Mode::Heat),
      static_cast<uint16_t>(Fcu::FanSpeed::Mid),
      static_cast<uint16_t>(Fcu::Swing::On));
  TEST_ASSERT_EQUAL_UINT8(0x01, multi[0]);
  TEST_ASSERT_EQUAL_UINT8(0x10, multi[1]);
  TEST_ASSERT_EQUAL_UINT8(0x00, multi[2]);
  TEST_ASSERT_EQUAL_UINT8(0x01, multi[3]); // Start reg 0x0001 (Reg 0 preserved)
  const uint16_t crc_m = ModbusRtu::calcCrc16(std::span<const uint8_t>(multi.data(), 13));
  TEST_ASSERT_EQUAL_UINT8(static_cast<uint8_t>(crc_m & 0xFF), multi[13]);
  TEST_ASSERT_EQUAL_UINT8(static_cast<uint8_t>(crc_m >> 8), multi[14]);
}

static void test_modbus_parse_status_response() {
  // 19B frame: [01 03 0E] + 7 regs (rsv/hdr, mode=Cool(1), fan=High(3), swing=On(2), err=0, target=23, room=26) + CRC16
  std::array<uint8_t, 19> resp = {
      0x01, 0x03, 0x0E,
      0x00, 0x00, // reg0: reserved
      0x00, 0x01, // reg1: Cool
      0x00, 0x03, // reg2: High
      0x00, 0x02, // reg3: Swing On
      0x00, 0x00, // reg4: error code
      0x00, 0x17, // reg5: target 23C
      0x00, 0x1A, // reg6: room 26C
      0x00, 0x00  // CRC placeholder
  };
  const uint16_t crc = ModbusRtu::calcCrc16(std::span<const uint8_t>(resp.data(), 17));
  resp[17] = static_cast<uint8_t>(crc & 0xFF);
  resp[18] = static_cast<uint8_t>(crc >> 8);

  const auto parsed = ModbusRtu::parseStatusResponse(resp);
  TEST_ASSERT_TRUE(parsed.has_value());
  TEST_ASSERT_TRUE(parsed->power);
  TEST_ASSERT_EQUAL_UINT16(static_cast<uint16_t>(Fcu::Mode::Cool),
                           static_cast<uint16_t>(parsed->mode));
  TEST_ASSERT_EQUAL_UINT16(static_cast<uint16_t>(Fcu::FanSpeed::High),
                           static_cast<uint16_t>(parsed->fan_speed));
  TEST_ASSERT_EQUAL_UINT16(static_cast<uint16_t>(Fcu::Swing::On),
                           static_cast<uint16_t>(parsed->swing));
  TEST_ASSERT_EQUAL_UINT8(23, parsed->target_temp);
  TEST_ASSERT_EQUAL_UINT8(26, parsed->room_temp);

  // Corrupt CRC must fail with CrcMismatch
  auto bad_crc = resp;
  bad_crc[18] ^= 0xFF;
  const auto err_res = ModbusRtu::parseStatusResponse(bad_crc);
  TEST_ASSERT_FALSE(err_res.has_value());
  TEST_ASSERT_EQUAL_UINT8(static_cast<uint8_t>(ModbusRtu::ModbusParseError::CrcMismatch),
                          static_cast<uint8_t>(err_res.error()));

  // Invalid length must fail with InvalidLength
  const auto short_res =
      ModbusRtu::parseStatusResponse(std::span<const uint8_t>(resp.data(), 10));
  TEST_ASSERT_FALSE(short_res.has_value());
  TEST_ASSERT_EQUAL_UINT8(static_cast<uint8_t>(ModbusRtu::ModbusParseError::InvalidLength),
                          static_cast<uint8_t>(short_res.error()));
}

void run_fcu_engine_tests() {
  RUN_TEST(test_modbus_crc16_golden_vectors);
  RUN_TEST(test_modbus_build_packets);
  RUN_TEST(test_modbus_parse_status_response);
}
