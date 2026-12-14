#pragma once

#include "freertos/FreeRTOS.h"

using TaskHandle_t = void *;

inline void vTaskDelay(TickType_t) {}
inline TaskHandle_t xTaskGetCurrentTaskHandle() { return nullptr; }
