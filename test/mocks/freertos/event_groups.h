#pragma once

#include "freertos/FreeRTOS.h"

using EventGroupHandle_t = void *;
using EventBits_t = uint32_t;

inline EventGroupHandle_t xEventGroupCreate() {
  static int dummy = 1;
  return &dummy;
}
inline EventBits_t xEventGroupSetBits(EventGroupHandle_t, EventBits_t bits) {
  return bits;
}
inline EventBits_t xEventGroupClearBits(EventGroupHandle_t, EventBits_t bits) {
  return bits;
}
inline EventBits_t xEventGroupGetBits(EventGroupHandle_t) { return 0; }
inline EventBits_t xEventGroupWaitBits(EventGroupHandle_t, EventBits_t, BaseType_t,
                                       BaseType_t, TickType_t) {
  return 0;
}
