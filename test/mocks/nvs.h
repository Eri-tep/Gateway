#pragma once

#include "esp_err.h"
#include <cstddef>
#include <cstdint>

typedef uint32_t nvs_handle_t;
typedef enum { NVS_READONLY = 0, NVS_READWRITE = 1 } nvs_open_mode_t;

inline esp_err_t nvs_open(const char *, nvs_open_mode_t, nvs_handle_t *out) {
  if (out)
    *out = 1;
  return ESP_ERR_NVS_NOT_FOUND;
}
inline void nvs_close(nvs_handle_t) {}
inline esp_err_t nvs_commit(nvs_handle_t) { return ESP_OK; }
inline esp_err_t nvs_erase_key(nvs_handle_t, const char *) { return ESP_OK; }
inline esp_err_t nvs_erase_all(nvs_handle_t) { return ESP_OK; }
inline esp_err_t nvs_get_u8(nvs_handle_t, const char *, uint8_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_get_i8(nvs_handle_t, const char *, int8_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_get_u16(nvs_handle_t, const char *, uint16_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_get_i16(nvs_handle_t, const char *, int16_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_get_u32(nvs_handle_t, const char *, uint32_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_get_i32(nvs_handle_t, const char *, int32_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_get_str(nvs_handle_t, const char *, char *, size_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_get_blob(nvs_handle_t, const char *, void *, size_t *) { return ESP_ERR_NVS_NOT_FOUND; }
inline esp_err_t nvs_set_u8(nvs_handle_t, const char *, uint8_t) { return ESP_OK; }
inline esp_err_t nvs_set_i8(nvs_handle_t, const char *, int8_t) { return ESP_OK; }
inline esp_err_t nvs_set_u16(nvs_handle_t, const char *, uint16_t) { return ESP_OK; }
inline esp_err_t nvs_set_i16(nvs_handle_t, const char *, int16_t) { return ESP_OK; }
inline esp_err_t nvs_set_u32(nvs_handle_t, const char *, uint32_t) { return ESP_OK; }
inline esp_err_t nvs_set_i32(nvs_handle_t, const char *, int32_t) { return ESP_OK; }
inline esp_err_t nvs_set_str(nvs_handle_t, const char *, const char *) { return ESP_OK; }
inline esp_err_t nvs_set_blob(nvs_handle_t, const char *, const void *, size_t) { return ESP_OK; }
