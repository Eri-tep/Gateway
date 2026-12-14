#pragma once

#include <cstdint>

inline uint32_t esp_rom_crc32_le(uint32_t crc, const uint8_t *buf, uint32_t len) {
  uint32_t c = ~crc;
  for (uint32_t i = 0; i < len; ++i) {
    c ^= buf[i];
    for (int b = 0; b < 8; ++b) {
      c = (c >> 1) ^ (0xEDB88320U & -(c & 1U));
    }
  }
  return ~c;
}
