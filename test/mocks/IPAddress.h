#pragma once

#include <array>
#include <cstdint>

class IPAddress {
private:
  std::array<uint8_t, 4> _octets{0, 0, 0, 0};

public:
  constexpr IPAddress() = default;
  constexpr IPAddress(uint8_t a, uint8_t b, uint8_t c, uint8_t d)
      : _octets{a, b, c, d} {}

  constexpr uint8_t operator[](int idx) const { return _octets[idx]; }
  constexpr uint8_t &operator[](int idx) { return _octets[idx]; }

  constexpr bool operator==(const IPAddress &other) const {
    return _octets == other._octets;
  }
  constexpr bool operator!=(const IPAddress &other) const {
    return !(*this == other);
  }
};
