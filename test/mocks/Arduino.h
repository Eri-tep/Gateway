#pragma once

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>

inline uint32_t g_mock_millis = 1000;

inline uint32_t millis() { return g_mock_millis; }
inline uint32_t micros() { return g_mock_millis * 1000U; }
inline void delay(uint32_t ms) { g_mock_millis += ms; }

#ifndef F
#define F(x) (x)
#endif

struct MockSerial {
  template <typename... Args> void printf(const char *, Args...) {}
  void print(const char *) {}
  void println(const char * = "") {}
};

inline MockSerial Serial;
