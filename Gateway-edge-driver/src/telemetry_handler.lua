local capabilities = require "st.capabilities"
local log = require "log"

local TelemetryHandler = {}

-- Helper to parse semantic version numbers
local function parse_version(v_str)
  local clean = (v_str or ""):gsub("^v", "")
  local major, minor, patch = clean:match("^(%d+)%.(%d+)%.?(%d*)")
  return tonumber(major) or 0, tonumber(minor) or 0, tonumber(patch) or 0
end

-- Helper to check if new_v is strictly newer than cur_v
local function is_newer_version(new_v, cur_v)
  local n_maj, n_min, n_pat = parse_version(new_v)
  local c_maj, c_min, c_pat = parse_version(cur_v)
  if n_maj ~= c_maj then return n_maj > c_maj end
  if n_min ~= c_min then return n_min > c_min end
  return n_pat > c_pat
end

-- Helper to compare primitive or table event values
local function values_equal(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  for k, v in pairs(a) do
    if not values_equal(v, b[k]) then return false end
  end
  for k, _ in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

-- Helper to emit component event safely with smart value deduplication
local function emit_event(device, comp, cap_event, force)
  if not (device and cap_event) then return end

  local target_comp = comp or (device.profile and device.profile.components and device.profile.components["main"])
  local c_id = (target_comp and target_comp.id) or "main"

  local cap_id = cap_event.capability_id
    or (type(cap_event.capability) == "table" and cap_event.capability.ID)
    or cap_event.capability
  local attr = cap_event.attribute_id
    or (type(cap_event.attribute) == "table" and cap_event.attribute.NAME)
    or cap_event.attribute

  local new_val
  if type(cap_event.state) == "table" and cap_event.state.value ~= nil then
    new_val = cap_event.state.value
  else
    new_val = cap_event.value
  end

  -- force(refresh 강제 발행): state_change는 값 테이블이 아니라 이벤트
  -- 메타데이터로 붙여야 플랫폼 중복 제거를 우회한다. 생성자 테이블 안에
  -- 넣으면 무시되어 동일값 이벤트가 드롭되고 타임스탬프가 갱신되지 않는다.
  if force then
    cap_event.state_change = true
  end

  local function dispatch()
    local ev, err
    if target_comp then
      ev, err = device:emit_component_event(target_comp, cap_event)
    else
      ev, err = device:emit_event(cap_event)
    end
    if err or ev == false then
      log.error(string.format("Failed to emit event: %s", tostring(err or "dispatch failed")))
      return false
    end
    return true
  end

  if cap_id == nil or attr == nil or new_val == nil then
    dispatch()
    return
  end

  local cache = device:get_field("__emit_cache")
  if not cache then
    cache = {}
    device:set_field("__emit_cache", cache)
  end

  local cache_key = tostring(c_id) .. ":" .. tostring(cap_id) .. ":" .. tostring(attr)
  local prev_val = cache[cache_key]

  -- 값이 변경되었거나 캐시가 없는 경우에만 방출 (force: refresh 강제 발행)
  if force or prev_val == nil or not values_equal(prev_val, new_val) then
    if dispatch() then
      cache[cache_key] = new_val
      device:set_field("__emit_cache", cache)
    end
  end
end

TelemetryHandler.emit_event = emit_event

-- Hysteresis helper: report the actual value only when it moves at least
-- `threshold` percentage points from the last reported value. No quantization,
-- no periodic forced publish; polling still observes every actual change.
local function hysteresis(device, field_key, raw_val, threshold)
  local val = math.floor(math.max(0, math.min(100, tonumber(raw_val) or 0)) + 0.5)
  local prev = device:get_field(field_key)
  if prev == nil or math.abs(val - prev) >= threshold then
    device:set_field(field_key, val)
    return val
  end
  return prev
end

-- Deadband + step quantization helper to suppress minor metric jitter (WiFi LQI only)
local function deadband_quantize(device, field_key, raw_val, step)
  local val = math.max(0, math.min(100, tonumber(raw_val) or 0))
  local prev = device:get_field(field_key)
  if prev == nil or math.abs(val - prev) >= step then
    local q = math.floor((val + step / 2) / step) * step
    q = math.max(0, math.min(100, q))
    device:set_field(field_key, q)
    return q
  end
  return prev
end

-- Unified rolling ticker interval (seconds) & max laps
local TICKER_INTERVAL = 10
local DEFAULT_TICKER_MAX_LAPS = 2

local function stop_master_ticker_if_empty(device, registry)
  if next(registry) == nil then
    local timer = device:get_field("master_roll_timer")
    if timer then
      device.thread:cancel_timer(timer)
      device:set_field("master_roll_timer", nil)
    end
  end
end

-- Ensure the single unified master rolling ticker is running
function TelemetryHandler.ensure_master_ticker(device)
  if device:get_field("master_roll_timer") then return end

  local timer = device.thread:call_on_schedule(TICKER_INTERVAL, function()
    local registry = device:get_field("ticker_registry") or {}
    local finished_ids = {}
    for ticker_id, entry in pairs(registry) do
      if entry.items and #entry.items > 1 and entry.cap and entry.comp then
        local next_idx = (entry.idx % #entry.items) + 1
        if next_idx == 1 then
          entry.laps = (entry.laps or 0) + 1
        end
        entry.idx = next_idx
        emit_event(device, entry.comp, entry.cap[entry.attr_name]({ value = entry.items[entry.idx] }))
        if entry.max_laps and (entry.laps or 0) >= entry.max_laps then
          table.insert(finished_ids, ticker_id)
        end
      else
        table.insert(finished_ids, ticker_id)
      end
    end

    for _, ticker_id in ipairs(finished_ids) do
      registry[ticker_id] = nil
      if ticker_id == "scan" then
        device:set_field("scan_items", nil)
      end
    end
    device:set_field("ticker_registry", registry)
    stop_master_ticker_if_empty(device, registry)
  end, "master_roll_timer")
  device:set_field("master_roll_timer", timer)
end

-- Unified ticker registration: registers items to the master tick cycle
function TelemetryHandler.register_ticker(device, comp, cap, attr_name, ticker_id, items, reset_idx, max_laps)
  if not cap or not items or #items == 0 then return end

  local registry = device:get_field("ticker_registry") or {}
  if #items <= 1 then
    registry[ticker_id] = nil
    device:set_field("ticker_registry", registry)
    if ticker_id == "scan" then
      device:set_field("scan_items", nil)
    end
    emit_event(device, comp, cap[attr_name]({ value = items[1] }))
    stop_master_ticker_if_empty(device, registry)
    return
  end

  local current = registry[ticker_id] or { idx = 1, laps = 0 }
  current.comp = comp
  current.cap = cap
  current.attr_name = attr_name
  current.items = items
  current.max_laps = max_laps or current.max_laps or DEFAULT_TICKER_MAX_LAPS

  if reset_idx or current.idx > #items then
    current.idx = 1
    current.laps = 0
  end

  registry[ticker_id] = current
  device:set_field("ticker_registry", registry)

  -- Emit initial/current value immediately
  emit_event(device, comp, cap[attr_name]({ value = items[current.idx] }))

  -- Ensure master ticker is active
  TelemetryHandler.ensure_master_ticker(device)
end

local register_ticker = TelemetryHandler.register_ticker

local REBOOT_REASON_MAP = {
  { pattern = "Low Heap", label = "Low Heap" },
  { pattern = "Software Restart", label = "Software Restart" },
  { pattern = "Remote Reboot", label = "Remote Reboot" },
  { pattern = "Power", label = "Power On" },
  { pattern = "CPU Panic", label = "CPU Panic" },
}

function TelemetryHandler.handle_telemetry(driver, device, data, force_publish)
  if not data or data.res ~= "ok" then
    log.warn("Invalid telemetry payload received from gateway")
    return
  end

  -- 자식 기기 오염 방지: 게이트웨이 기기가 아닌 경우 즉시 리턴
  if device.device_network_id ~= "esp32_wallpad_gateway_ctrl" then
    log.warn("Attempted to run gateway telemetry report on non-gateway device: " .. tostring(device.label))
    return
  end

  local comp_main = device.profile.components["main"]
  local comp_wallpad = device.profile.components["wallpad"] or comp_main
  local comp_diag = device.profile.components["diagnostics"] or comp_main
  local comp_logs = device.profile.components["logs"] or comp_main
  local comp_net = device.profile.components["network"] or comp_main
  local comp_ota = device.profile.components["ota"] or comp_main

  if not comp_main then
    log.error("Main component not found in profile")
    return
  end

  -- 진단 속성(cpuLoad·ram·flash·wifi) 주기 강제 발행: 값이 안정적이면
  -- 히스테리시스·데드밴드와 중복 제거로 무기한 무발행이 되어 중단으로
  -- 오인된다. 마지막 강제 발행 후 1시간이 지난 폴링에서 실제값을
  -- state_change 메타데이터로 강제 발행한다(refresh도 기준 시각 갱신).
  local DIAG_FORCE_INTERVAL = 3600
  local now_ts = os.time()
  local last_force_ts = device:get_field("last_diag_force_ts")
  local diag_force = force_publish or last_force_ts == nil
    or (now_ts - last_force_ts) >= DIAG_FORCE_INTERVAL
  if diag_force then
    device:set_field("last_diag_force_ts", now_ts)
  end

  log.info("📊 ══════════════ [ESP32 GATEWAY 6-CARD TELEMETRY REPORT] ══════════════")
  data.system = data.system or {}
  data.wifi = data.wifi or {}
  data.ota = data.ota or {}
  data.profile = data.profile or {}
  data.cache = data.cache or {}

  -- ═══════════════════════════════════════════════════════════════════════════
  -- CARD 1: Devices (최상단 단독 카드 - 23/23)
  -- ═══════════════════════════════════════════════════════════════════════════
  if data.cache then
    local total = data.cache.total_devices or 0
    local active = data.cache.online_devices or 0
    local health_str = string.format("%d/%d", active, total)
    local cap_health = capabilities["digituniverse06711.device"]
    if cap_health then
      emit_event(device, comp_main, cap_health.deviceHealth({ value = health_str }))
    end
  end

  local cap_mgr = capabilities["digituniverse06711.deviceManager"]
  if cap_mgr then
    emit_event(device, comp_main, cap_mgr.action({ value = "idle" }))
  end

  -- ═══════════════════════════════════════════════════════════════════════════
  -- CARD 2: Wallpad (월패드 프로토콜 & Auto-Probing 리셋)
  -- ═══════════════════════════════════════════════════════════════════════════

  -- 2-0. Switch (Auto-Probing Reset 스위치) 🟦 대표 파란 헤더
  emit_event(device, comp_wallpad, capabilities.switch.switch.off())

  -- 2-1. Protocol Profile Name (Auto Detect / Custom Name)
  local slot = (data.profile and data.profile.active_slot) or 0
  local raw_key = data.profile and data.profile.active_key
  local label_key
  if slot == 0 then
    label_key = "Auto Detect"
  elseif slot == 1 then
    label_key = (raw_key and raw_key ~= "" and not raw_key:match("^Custom")) and raw_key or "The_Astin"
  else
    label_key = (raw_key and raw_key ~= "" and not raw_key:match("^Custom")) and raw_key or "Custom " .. tostring(slot)
  end
  local final_profile_str = label_key

  local cap_pname = capabilities["digituniverse06711.profile"]
  if cap_pname then
    emit_event(device, comp_wallpad, cap_pname.profileName({ value = final_profile_str }))
  end

  local prof = data.profile or {}

  -- 2-2. Catalog Match (e.g. "Hyundai HT")
  local cat_match = prof.catalog_match or "None"
  cat_match = cat_match:gsub("%s*%b()", "")
  local cap_match = capabilities["digituniverse06711.catalogMatch"]
  if cap_match then
    emit_event(device, comp_wallpad, cap_match.match({ value = cat_match }))
  end

  -- 2-3. Device Groups (e.g. "6 Groups")
  local bp_status = prof.blueprints or "0 Groups"
  bp_status = bp_status:gsub("%s*%b()", "")
  local cap_bp = capabilities["digituniverse06711.deviceGroups"]
  if cap_bp then
    emit_event(device, comp_wallpad, cap_bp.status({ value = bp_status }))
  end

  -- ═══════════════════════════════════════════════════════════════════════════
  -- CARD 3: Gateway (게이트웨이 시스템 & 리소스)
  -- ═══════════════════════════════════════════════════════════════════════════

  -- 3-0. Switch (시스템 재부팅 스위치) 🟦 대표 파란 헤더
  emit_event(device, comp_diag, capabilities.switch.switch.off())

  -- 3-1. Cpu (접두사 제거: Core0(X%), Core1(Y%), 실제값·2% 히스테리시스)
  local c0, c1
  if diag_force then
    -- refresh/주기: 2pp 히스테리시스 우회, 실제값으로 기준값도 갱신
    c0 = math.floor(math.max(0, math.min(100, tonumber(data.system and data.system.cpu0_load) or 0)) + 0.5)
    c1 = math.floor(math.max(0, math.min(100, tonumber(data.system and data.system.cpu1_load) or 0)) + 0.5)
    device:set_field("cpu0_load_h", c0)
    device:set_field("cpu1_load_h", c1)
  else
    c0 = hysteresis(device, "cpu0_load_h", (data.system and data.system.cpu0_load) or 0, 2)
    c1 = hysteresis(device, "cpu1_load_h", (data.system and data.system.cpu1_load) or 0, 2)
  end
  local cpu_str = string.format("Core0(%d%%), Core1(%d%%)", c0, c1)
  local cap_cpu = capabilities["digituniverse06711.cpu"]
  if cap_cpu then
    emit_event(device, comp_diag, cap_cpu.cpuLoad({ value = cpu_str }), diag_force)
  end

  -- 3-2. Ram (접두사 제거: X% (Y / 320 KB), 실제값·2% 히스테리시스)
  local free_heap = (data.system and data.system.free_heap_kb) or 77
  local raw_used_heap = math.max(0, math.min(320, 320 - free_heap))
  local raw_ram_pct = math.floor(raw_used_heap * 100 / 320 + 0.5)
  local prev_ram_pct = device:get_field("ram_pct_h")
  local used_heap, ram_pct
  if diag_force or prev_ram_pct == nil or math.abs(raw_ram_pct - prev_ram_pct) >= 2 then
    used_heap = math.floor(raw_used_heap + 0.5)
    ram_pct = raw_ram_pct
    device:set_field("ram_pct_h", ram_pct)
    device:set_field("ram_used_h", used_heap)
  else
    ram_pct = prev_ram_pct
    used_heap = device:get_field("ram_used_h") or math.floor(raw_used_heap + 0.5)
  end
  local ram_str = string.format("%d%% (%d / 320 KB)", ram_pct, used_heap)
  local cap_ram = capabilities["digituniverse06711.ram"]
  if cap_ram then
    emit_event(device, comp_diag, cap_ram.ram({ value = ram_str }), diag_force)
  end

  -- 3-3. Flash (접두사 제거: X% (Y / Z MB))
  local sys = data.system or {}
  local f_total = tonumber(sys.flash_total_mb or sys.flash_size_mb or sys.flash_total or sys.flash_mb)
  local f_used = tonumber(sys.flash_used_mb or sys.flash_used)
  local rom_pct = tonumber(sys.flash_pct or sys.flash_usage_pct)

  if f_total and f_used then
    rom_pct = rom_pct or math.floor(f_used * 100 / f_total)
  elseif f_total and not f_used and rom_pct then
    f_used = (f_total * rom_pct) / 100
  elseif not f_total then
    f_total = 8.19
    f_used = f_used or 3.98
    rom_pct = rom_pct or 49
  end
  local flash_str = string.format("%d%% (%.2f / %.2f MB)", rom_pct or 49, f_used or 3.98, f_total or 8.19)
  local cap_flash = capabilities["digituniverse06711.flash"]
  if cap_flash then
    emit_event(device, comp_diag, cap_flash.flash({ value = flash_str }), diag_force)
  end

  -- ═══════════════════════════════════════════════════════════════════════════
  -- CARD 4: Logs (진단 로그 & 코어 덤프 개별 표기)
  -- ═══════════════════════════════════════════════════════════════════════════

  -- 4-0. Switch (진단 로그 초기화 스위치) 🟦 대표 파란 헤더
  emit_event(device, comp_logs, capabilities.switch.switch.off())

  -- 4-1. Logview (비어있을 시 '-' 표기)
  local log_display = "-"
  if data.diagnostics and data.diagnostics.reboot_logs and #data.diagnostics.reboot_logs > 0 then
    local top = data.diagnostics.reboot_logs[1]
    local raw_reason = top.reason or "Unknown"
    local reason_short = raw_reason
    for _, item in ipairs(REBOOT_REASON_MAP) do
      if raw_reason:match(item.pattern) then
        reason_short = item.label
        break
      end
    end
    log_display = reason_short
  end
  local cap_rlog = capabilities["digituniverse06711.logHistory"]
  if cap_rlog then
    emit_event(device, comp_logs, cap_rlog.history({ value = log_display }))
  end

  -- 4-2. Crashdump (비어있을 시 '-' 표기)
  local crash_display = "-"
  if data.diagnostics and data.diagnostics.coredump and data.diagnostics.coredump.valid then
    local cd = data.diagnostics.coredump
    crash_display = string.format("Panic Task %s", cd.task or "main")
  end
  local cap_cd = capabilities["digituniverse06711.crashDump"]
  if cap_cd then
    emit_event(device, comp_logs, cap_cd.details({ value = crash_display }))
  end

  -- ═══════════════════════════════════════════════════════════════════════════
  -- CARD 5: Network (네트워크 정보 & WiFi 스캔)
  -- ═══════════════════════════════════════════════════════════════════════════

  -- 5-0. Switch (WiFi 스캔 스위치) 🟦 대표 파란 헤더
  emit_event(device, comp_net, capabilities.switch.switch.off())

  -- 5-1. Scan (Ready / N APs Found or Active Rolling Scan)
  local cap_scan = capabilities["digituniverse06711.scan"]
  local scan_items = device:get_field("scan_items")
  if scan_items and #scan_items > 0 then
    register_ticker(device, comp_net, cap_scan, "scanResult", "scan", scan_items)
  else
    local last_scan = device:get_field("last_scan_result") or "Ready"
    if cap_scan then
      emit_event(device, comp_net, cap_scan.scanResult({ value = last_scan }))
    end
  end

  -- 5-2. WiFi Info (10% 데드밴드 양자화)
  local wifi_data = data.wifi or {}
  local ssid = (wifi_data.ssid and wifi_data.ssid ~= "") and wifi_data.ssid or "Disconnected"
  local rssi = wifi_data.rssi or (sys and sys.wifi_rssi)
  local wifi_display
  if ssid == "Disconnected" then
    device:set_field("wifi_lqi_q", nil)
    wifi_display = "Disconnected (0%)"
  elseif rssi then
    local raw_lqi = math.min(100, math.max(0, 2 * (rssi + 100)))
    local lqi
    if diag_force then
      lqi = math.floor(raw_lqi + 0.5)
      device:set_field("wifi_lqi_q", lqi)
    else
      lqi = deadband_quantize(device, "wifi_lqi_q", raw_lqi, 10)
    end
    wifi_display = string.format("%s (%d%%)", ssid, lqi)
  else
    wifi_display = string.format("%s (70%%)", ssid)
  end
  local cap_winfo = capabilities["digituniverse06711.wifi"]
  if cap_winfo then
    emit_event(device, comp_net, cap_winfo.wifiInfo({ value = wifi_display }), diag_force)
  end

  -- 5-3. WiFi Mode
  local ip_addr = (data.wifi and data.wifi.ip and data.wifi.ip ~= "") and data.wifi.ip or "172.30.1.3"
  local ap_ip_str = "172.30.2.1"
  local raw_wmode = (data.wifi and data.wifi.mode) or "STA"
  local mode_str
  if raw_wmode:match("AP") and raw_wmode:match("STA") then
    mode_str = string.format("STA + AP (%s)", ap_ip_str)
  elseif raw_wmode == "AP" then
    mode_str = string.format("AP (%s)", ap_ip_str)
  else
    mode_str = string.format("STA (%s)", ip_addr)
  end
  local cap_wmode = capabilities["digituniverse06711.mode"]
  if cap_wmode then
    emit_event(device, comp_net, cap_wmode.wifiMode({ value = mode_str }))
  end

  -- ═══════════════════════════════════════════════════════════════════════════
  -- CARD 6: Firmware & OTA (펌웨어 관리 & OTA)
  -- ═══════════════════════════════════════════════════════════════════════════

  -- 6-0. Switch (OTA 업데이트 시작 스위치) 🟦 대표 파란 헤더
  emit_event(device, comp_ota, capabilities.switch.switch.off())

  -- 6-1. Version (OTA 진행 시 Updating % 표시)
  local cur_fw = data.system and data.system.firmware
  if cur_fw and cur_fw ~= "" then
    if not cur_fw:match("^v") then cur_fw = "v" .. cur_fw end
  else
    cur_fw = "Unknown"
  end

  local latest_fw = (data.system and data.system.latest_firmware) or (data.ota and data.ota.latest_firmware)
  local fw_display = cur_fw
  if latest_fw and latest_fw ~= "" then
    if not latest_fw:match("^v") then latest_fw = "v" .. latest_fw end
    if is_newer_version(latest_fw, cur_fw) then
      fw_display = string.format("%s ➔ %s", cur_fw, latest_fw)
    end
  end

  -- OTA 진행 중이거나 에러 발생 시 Version 항목에 상태 출력
  if data.ota then
    if data.ota.in_progress then
      fw_display = string.format("Updating %d%%", data.ota.progress_pct or 0)
    elseif data.ota.last_error and data.ota.last_error ~= "" then
      fw_display = string.format("OTA Error: %s", data.ota.last_error)
    end
  end

  local cap_fw = capabilities["digituniverse06711.version"]
  if cap_fw then
    emit_event(device, comp_ota, cap_fw.version({ value = fw_display }))
  end

  -- 6-2. Build (순회 제거, Build: 접두사 제거, 단독 고정 표시)
  local up_s = (data.system and data.system.uptime_s) or 0
  local stab_str = "Stable"
  if up_s < 120 then
    stab_str = "Pending"
  elseif data.diagnostics and data.diagnostics.coredump and data.diagnostics.coredump.valid then
    stab_str = "Crash 1"
  end
  local build_str = string.format("%s (Idle)", stab_str)

  local cap_ostate = capabilities["digituniverse06711.build"]
  if cap_ostate then
    emit_event(device, comp_ota, cap_ostate.build({ value = build_str }))
  end

  -- 6-3. Uptime: Firmware 카드의 제일 하단에 배치 (%dd %dh 형식)
  local up_days = math.floor(up_s / 86400)
  local up_hours = math.floor((up_s % 86400) / 3600)
  local up_str = string.format("%dd %dh", up_days, up_hours)
  local cap_uptime = capabilities["digituniverse06711.uptime"]
  if cap_uptime then
    emit_event(device, comp_ota, cap_uptime.uptime({ value = up_str }))
  end

  -- ═══════════════════════════════════════════════════════════════════════════
  -- DOORPHONE CHILD DEVICE: 호출 감지 상태 업데이트 (세대 도어 & 로비 도어)
  -- ═══════════════════════════════════════════════════════════════════════════
  if data.doorphone then
    TelemetryHandler.handle_doorphone_event(driver, data.doorphone)
  end

  log.info("📊 ═══════════════════════════════════════════════════════════════════════")
end

-- Module-level doorphone motion helper (Zero per-event closure allocation)
local function update_door_motion(dev, comp, is_active, comp_name, log_name)
  if not (dev and comp) then return end
  local cap_motion = capabilities.motionSensor
  if not cap_motion then return end

  local field_name = "doorphone_motion_timer_" .. comp_name
  local state_field = "doorphone_motion_state_" .. comp_name
  local prev_timer = dev:get_field(field_name)
  if prev_timer then
    dev.thread:cancel_timer(prev_timer)
    dev:set_field(field_name, nil)
  end

  if is_active then
    dev:set_field(state_field, "active")
    log.info(string.format("🚪 [DOORPHONE REALTIME] %s Motion -> ACTIVE (호출 중)", log_name))
    dev:emit_component_event(comp, cap_motion.motion.active({ state_change = true }))
    local t = dev.thread:call_with_delay(30, function()
      dev:set_field(field_name, nil)
      if dev:get_field(state_field) ~= "inactive" then
        dev:set_field(state_field, "inactive")
        log.info(string.format("🚪 [DOORPHONE AUTO-RESET] %s Motion -> INACTIVE (30s 타임아웃 자동 복구)", log_name))
        dev:emit_component_event(comp, cap_motion.motion.inactive())
      end
    end)
    dev:set_field(field_name, t)
  else
    local prev_state = dev:get_field(state_field)
    if prev_state == nil then
      local latest = dev:get_latest_state(comp.id or comp_name, cap_motion.ID, cap_motion.motion.NAME)
      if latest == "inactive" then
        dev:set_field(state_field, "inactive")
        return
      end
    elseif prev_state == "inactive" then
      return
    end
    dev:set_field(state_field, "inactive")
    log.info(string.format("🚪 [DOORPHONE REALTIME] %s Motion -> INACTIVE (대기)", log_name))
    dev:emit_component_event(comp, cap_motion.motion.inactive())
  end
end

local DOORPHONE_HANDLERS = {
  doorphone_front = function(dev, c_main, front_bell, lobby_bell)
    update_door_motion(dev, c_main, front_bell, "main", "Front Door")
  end,
  doorphone_lobby = function(dev, c_main, front_bell, lobby_bell)
    update_door_motion(dev, c_main, lobby_bell, "main", "Lobby Door")
  end,
  doorphone = function(dev, c_main, front_bell, lobby_bell)
    local c_lobby = dev.profile.components["lobby"]
    update_door_motion(dev, c_main, front_bell, "main", "Front Door")
    update_door_motion(dev, c_lobby, lobby_bell, "lobby", "Lobby Door")
  end
}

-- ═══════════════════════════════════════════════════════════════════════════
-- 실시간 도어폰 이벤트 핸들러 (CH6 Server Push 즉시 처리)
-- ═══════════════════════════════════════════════════════════════════════════
function TelemetryHandler.handle_doorphone_event(driver, event_data)
  if not event_data then return end
  local front_bell = event_data.front_bell
  local lobby_bell = event_data.lobby_bell

  for _, dev in ipairs(driver:get_devices()) do
    local p_key = dev.parent_assigned_child_key
    local c_main = dev.profile.components["main"]
    local h = DOORPHONE_HANDLERS[p_key]
    if h then
      h(dev, c_main, front_bell, lobby_bell)
    end
  end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 장치 클래스별 텔레메트리 디스패치 테이블 및 핸들러 (Table-Driven Pattern)
-- ═══════════════════════════════════════════════════════════════════════════

local FCU_VAL_TO_THERMO_MODE = { [1] = "cool", [2] = "heat", [3] = "fanOnly" }
local FCU_VAL_TO_FAN_MODE = { [1] = "low", [2] = "medium", [3] = "high", [4] = "auto" }
local FCU_ERR_MAP = {
  [0] = "정상",
  [1] = "실내센서 이상 (E1)",
  [2] = "배관센서 이상 (E2)",
  [3] = "드레인 수위 경보 (E3)",
  [4] = "팬 모터 이상 (E4)",
  [5] = "통신 이상 (E5)",
  [6] = "동결 방지 보호 (E6)",
}

local function emit_elevator_state(dev, is_calling, hist_text)
  if capabilities.switch then
    local sw_evt = is_calling and capabilities.switch.switch.on() or capabilities.switch.switch.off()
    emit_event(dev, nil, sw_evt)
  end
  local cap_hist = capabilities["digituniverse06711.history"]
  if cap_hist then
    emit_event(dev, nil, cap_hist.history({ value = hist_text }))
  end
end

local ELEVATOR_FSM = {
  [1] = { -- Calling 상태 (pwr == 1)
    emit = function(dev)
      emit_elevator_state(dev, true, "호출 중")
    end
  },
  [0] = { -- Idle 상태 (pwr == 0)
    emit = function(dev)
      emit_elevator_state(dev, false, "대기 중")
    end
  }
}

local function transition_elevator_state(dev, target_pwr, delay_sec)
  local timer_key = "ev_arrival_timer"
  local existing = dev:get_field(timer_key)
  if existing then
    dev.thread:cancel_timer(existing)
    dev:set_field(timer_key, nil)
  end

  local fsm_entry = ELEVATOR_FSM[target_pwr]
  if not fsm_entry then return end

  local function apply_transition()
    dev:set_field(timer_key, nil)
    fsm_entry.emit(dev)
  end

  if not delay_sec or delay_sec <= 0 then
    apply_transition()
  else
    local t = dev.thread:call_with_delay(delay_sec, apply_transition, timer_key)
    dev:set_field(timer_key, t)
  end
end

local TEMP_STABLE_SEC = 60
local TEMP_JUMP_C = 2

local function emit_temperature_stable(dev, comp, val)
  if not (dev and capabilities.temperatureMeasurement) then return end
  val = tonumber(val)
  if not val or val <= 0 then return end

  local function cancel_temp_timer()
    local t = dev:get_field("temp_stable_timer")
    if t then
      dev.thread:cancel_timer(t)
      dev:set_field("temp_stable_timer", nil)
    end
  end

  local function publish(v)
    dev:set_field("__temp_last", v)
    dev:set_field("__temp_pending", nil)
    emit_event(dev, comp, capabilities.temperatureMeasurement.temperature({ value = v, unit = "C" }))
  end

  local last = dev:get_field("__temp_last")
  if last == nil then
    cancel_temp_timer()
    publish(val)
    return
  end

  if val == last then
    cancel_temp_timer()
    dev:set_field("__temp_pending", nil)
    return
  end

  if math.abs(val - last) >= TEMP_JUMP_C then
    cancel_temp_timer()
    publish(val)
    return
  end

  if val == dev:get_field("__temp_pending") then
    return
  end

  cancel_temp_timer()
  dev:set_field("__temp_pending", val)
  local t = dev.thread:call_with_delay(TEMP_STABLE_SEC, function()
    dev:set_field("temp_stable_timer", nil)
    if dev:get_field("__temp_pending") == val then
      publish(val)
    end
  end, "temp_stable_timer")
  dev:set_field("temp_stable_timer", t)
end

local DEVICE_TELEMETRY_HANDLERS = {
  ["switch"] = function(dev, event_data)
    if event_data.power ~= nil and capabilities.switch then
      local comp_main = dev.profile.components["main"]
      local sw_evt = (event_data.power == 1) and capabilities.switch.switch.on() or capabilities.switch.switch.off()
      emit_event(dev, comp_main, sw_evt)
    end
  end,

  ["momentary"] = function(dev, event_data)
    local pwr = tonumber(event_data.power) or 0
    transition_elevator_state(dev, pwr)
  end,

  ["outlet"] = function(dev, event_data)
    local comp_main = dev.profile.components["main"]
    if event_data.power ~= nil and capabilities.switch then
      local sw_evt = (event_data.power == 1) and capabilities.switch.switch.on() or capabilities.switch.switch.off()
      emit_event(dev, comp_main, sw_evt)
    end

    local cur_month = os.date("%Y-%m")
    local last_month = dev:get_field("last_energy_month")
    local monthly_kwh = dev:get_field("monthly_energy_kwh") or 0.0

    if last_month ~= cur_month then
      monthly_kwh = 0.0
      dev:set_field("monthly_energy_kwh", 0.0, { persist = true })
      dev:set_field("last_energy_month", cur_month, { persist = true })
      log.info(string.format("📅 [OUTLET] New month (%s) detected! Reset monthly energy to 0.0 kWh", cur_month))
    end

    if event_data.power_w ~= nil then
      local p_w = tonumber(event_data.power_w) or 0.0
      local now_ts = os.time()
      local last_ts = dev:get_field("last_power_ts") or now_ts
      local dt = math.max(0, now_ts - last_ts)

      -- 30초 이상 연결 단절 후 첫 수신이거나, 전원이 꺼져있거나, 대기전력 미만이면 누적하지 않고 타임스탬프만 동기화
      local is_power_on = (event_data.power == 1) or (event_data.power == nil and p_w > 0.5)
      if dt > 0 and dt <= 30 and p_w > 0.5 and is_power_on then
        monthly_kwh = monthly_kwh + (p_w * dt / 3600000.0)
        -- 인메모리 필드로 실시간 누적 (Flash wear 방지)
        dev:set_field("monthly_energy_kwh", monthly_kwh)

        -- 5분 주기(300초) 또는 최초 1회만 Flash에 동기화
        local last_persist_ts = dev:get_field("last_energy_persist_ts") or 0
        if (now_ts - last_persist_ts) >= 300 then
          dev:set_field("monthly_energy_kwh", monthly_kwh, { persist = true })
          dev:set_field("last_energy_persist_ts", now_ts)
        end
      elseif not is_power_on then
        -- 전원이 꺼질 때 최종 누적량 Flash 커밋
        dev:set_field("monthly_energy_kwh", monthly_kwh, { persist = true })
      end
      dev:set_field("last_power_ts", now_ts)

      if capabilities.powerMeter then
        emit_event(dev, comp_main, capabilities.powerMeter.power({ value = p_w, unit = "W" }))
      end
      if capabilities.energyMeter then
        local kwh_val = math.floor(monthly_kwh * 1000 + 0.5) / 1000
        emit_event(dev, comp_main, capabilities.energyMeter.energy({ value = kwh_val, unit = "kWh" }))
      end
    end
  end,

  ["thermostat"] = function(dev, event_data)
    local comp_main = dev.profile.components["main"]
    local is_away = (event_data.power == 2)
    local is_on = (event_data.power == 1 or is_away)

    if event_data.power ~= nil then
      if dev:supports_capability_by_id(capabilities.switch.ID) then
        emit_event(dev, comp_main, is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off())
      end
      local cap_away = capabilities["digituniverse06711.heatingAway"]
      if cap_away and dev:supports_capability_by_id(cap_away.ID) then
        emit_event(dev, comp_main, cap_away.away(is_away and "on" or "off"))
      end
      if capabilities.thermostatMode and dev:supports_capability_by_id(capabilities.thermostatMode.ID) then
        local mode_str = (event_data.power == 1) and "heat" or (is_away and "away" or "off")
        emit_event(dev, comp_main, capabilities.thermostatMode.thermostatMode(mode_str))
      end
    end

    local comp_temp = dev.profile.components["temperature"] or comp_main

    -- 월패드에서 전달된 실제 target_temp 처리
    local target_temp = event_data.target_temp
    if target_temp and target_temp >= 10 and target_temp <= 35 then
      if capabilities.thermostatHeatingSetpoint then
        local sp_evt = capabilities.thermostatHeatingSetpoint.heatingSetpoint({ value = target_temp, unit = "C" })
        emit_event(dev, comp_temp, sp_evt)
      end
    end

    if event_data.current_temp and event_data.current_temp > 0 then
      if capabilities.temperatureMeasurement then
        local cur_evt = capabilities.temperatureMeasurement.temperature({ value = event_data.current_temp, unit = "C" })
        emit_event(dev, comp_temp, cur_evt)
      end
    end
  end,

  ["vent"] = function(dev, event_data)
    local comp_main = dev.profile.components["main"]
    local has_fan_speed = capabilities.fanSpeed and dev:supports_capability_by_id(capabilities.fanSpeed.ID)
    local cap_vent = capabilities["digituniverse06711.ventmode"]
    local cap_speed = capabilities["digituniverse06711.ventspeed"]

    if event_data.power == 0 then
      if capabilities.switch then
        emit_event(dev, comp_main, capabilities.switch.switch.off())
      end
      if has_fan_speed then
        emit_event(dev, comp_main, capabilities.fanSpeed.fanSpeed(0))
      end
    else
      if capabilities.switch then
        emit_event(dev, comp_main, capabilities.switch.switch.on())
      end

      -- 1. 풍량 상태 (ventspeed: low, medium, high / fanSpeed: 1~3)
      local spd = tonumber(event_data.fan_speed) or 1
      if spd < 1 or spd > 3 then spd = 1 end
      local spd_map = { [1] = "low", [2] = "medium", [3] = "high" }
      local spd_str = spd_map[spd] or "low"
      if cap_speed and dev:supports_capability_by_id(cap_speed.ID) then
        emit_event(dev, comp_main, cap_speed.ventSpeed(spd_str))
      end
      if has_fan_speed then
        emit_event(dev, comp_main, capabilities.fanSpeed.fanSpeed(spd))
      end

      -- 2. 운전 모드 상태 (1: normal, 2: bypass, 3: auto, 4: clean)
      local mode_num = tonumber(event_data.vent_mode) or 1
      local mode_map = { [1] = "normal", [2] = "bypass", [3] = "auto", [4] = "clean" }
      local mode_str = mode_map[mode_num] or "normal"
      if cap_vent and dev:supports_capability_by_id(cap_vent.ID) then
        emit_event(dev, comp_main, cap_vent.ventMode({ value = mode_str }))
      end
    end
  end,

  ["gas"] = function(dev, event_data)
    local comp_main = dev.profile.components["main"]
    if capabilities.valve then
      local v_evt = (event_data.valve == "closed") and capabilities.valve.valve.closed() or capabilities.valve.valve.open()
      emit_event(dev, comp_main, v_evt)
    end
  end,

  ["fcu"] = function(dev, event_data)
    local comp_main = dev.profile.components["main"]
    -- 1. 전원 상태 (main component)
    if event_data.power == 1 then
      emit_event(dev, comp_main, capabilities.switch.switch.on())

      -- 운전 모드 (digituniverse06711.fcuMode: cool/heat/fanOnly)
      local cap_mode = capabilities["digituniverse06711.fcuMode"]
      if cap_mode and event_data.mode ~= nil then
        local mode_str = FCU_VAL_TO_THERMO_MODE[event_data.mode] or dev:get_field("saved_fcu_mode") or "cool"
        emit_event(dev, comp_main, cap_mode.mode(mode_str))
      end

      -- 풍량 (digituniverse06711.fcuFanSpeed: auto/high/medium/low)
      local cap_fan = capabilities["digituniverse06711.fcuFanSpeed"]
      if cap_fan and event_data.fan_speed ~= nil then
        local fan_str = FCU_VAL_TO_FAN_MODE[event_data.fan_speed] or dev:get_field("saved_fcu_fan") or "auto"
        emit_event(dev, comp_main, cap_fan.fanSpeed(fan_str))
      end

      -- 희망 설정 온도 (digituniverse06711.fcuSetpoint) - 켜져 있을 때만 실제 에어컨 세팅값 반영
      local cap_sp = capabilities["digituniverse06711.fcuSetpoint"]
      if event_data.target_temp and cap_sp then
        emit_event(dev, comp_main, cap_sp.setpoint({ value = event_data.target_temp, unit = "°C" }))
      end

      -- 바람 방향 (digituniverse06711.fcuOscillation: fixed / swing) - 켜져 있을 때만 실제 에어컨 스윙 반영
      local cap_osc = capabilities["digituniverse06711.fcuOscillation"]
      if cap_osc and event_data.swing ~= nil then
        local swing_str = (event_data.swing == 2) and "swing" or "fixed"
        emit_event(dev, comp_main, cap_osc.oscillation(swing_str))
      end
    else
      emit_event(dev, comp_main, capabilities.switch.switch.off())
    end

    -- 4. 실내 측정 온도 (temperatureMeasurement)
    if event_data.current_temp and capabilities.temperatureMeasurement then
      emit_temperature_stable(dev, comp_main, event_data.current_temp)
    end

    -- 5. 켜져 있고(power==1) 송풍(fanOnly) 외 유효한 냉방/난방 모드일 때만 '원복용 마지막 정상 상태' 격리 보존
    local is_cool_heat = (event_data.mode == 1 or event_data.mode == 2)
    if event_data.power == 1 and is_cool_heat then
      local valid_mode = FCU_VAL_TO_THERMO_MODE[event_data.mode]
      if valid_mode and dev:get_field("saved_fcu_mode") ~= valid_mode then
        dev:set_field("saved_fcu_mode", valid_mode, { persist = true })
      end
      if event_data.target_temp and event_data.target_temp >= 18 and event_data.target_temp <= 30 then
        if dev:get_field("saved_fcu_temp") ~= event_data.target_temp then
          dev:set_field("saved_fcu_temp", event_data.target_temp, { persist = true })
        end
      end
      local valid_fan = FCU_VAL_TO_FAN_MODE[event_data.fan_speed]
      if valid_fan and dev:get_field("saved_fcu_fan") ~= valid_fan then
        dev:set_field("saved_fcu_fan", valid_fan, { persist = true })
      end
      -- 기기가 실제로 swing == 2(회전)로 구동 완료되었을 때만 saved_fcu_osc를 갱신
      if event_data.swing == 2 and dev:get_field("saved_fcu_osc") ~= "swing" then
        dev:set_field("saved_fcu_osc", "swing", { persist = true })
      end
    end

    -- 5. FCU 정보 및 에러 코드 모니터링 (digituniverse06711.fcuInfo)
    local cap_info = capabilities["digituniverse06711.fcuInfo"]
    if cap_info and event_data.error ~= nil then
      local code = tonumber(event_data.error) or 0
      local info_str = FCU_ERR_MAP[code] or string.format("기타 이상 (Code %d)", code)
      dev:set_field("last_fcu_info", info_str, { persist = true })
      emit_event(dev, comp_main, cap_info.info(info_str))
    end
  end
}

local DEV_KEY_CACHE = {}
local function get_memoized_dev_key(d_id, s1, s2)
  local k1 = DEV_KEY_CACHE[d_id]
  if not k1 then
    k1 = {}
    DEV_KEY_CACHE[d_id] = k1
  end
  local k2 = k1[s1]
  if not k2 then
    k2 = {}
    k1[s1] = k2
  end
  local key = k2[s2]
  if not key then
    key = string.format("dev_%02X_%d_%d", d_id, s1, s2)
    k2[s2] = key
  end
  return key
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 실시간 기기 상태 이벤트 핸들러 (CH6 Server Push)
-- ═══════════════════════════════════════════════════════════════════════════
function TelemetryHandler.handle_device_state_event(driver, event_data)
  if not event_data then return end
  local d_id = tonumber(event_data.dev_id)
  local s1 = tonumber(event_data.sub1)
  local s2 = tonumber(event_data.sub2)
  if not d_id or not s1 or not s2 then return end

  local target_key = get_memoized_dev_key(d_id, s1, s2)
  local d_cls = event_data.class or "switch"

  -- Fast-Path O(1) lookup via gateway child_map cache
  local dev = nil
  for _, g_dev in ipairs(driver:get_devices()) do
    if g_dev.device_network_id == "esp32_wallpad_gateway_ctrl" then
      local child_map = g_dev:get_field("child_map")
      if child_map then
        dev = child_map[target_key]
      end
      break
    end
  end

  -- Fallback to linear search if cache miss (e.g. newly added device)
  if not dev then
    for _, d in ipairs(driver:get_devices()) do
      if d.parent_assigned_child_key == target_key then
        dev = d
        break
      end
    end
  end

  if dev then
    log.info(string.format("📡 [DEVICE STATE] %s (%s) State Update: Power=%s, Class=%s",
                           dev.label, target_key, tostring(event_data.power), d_cls))

    -- Physical ACK confirmation check: cancel rollback timer if pending control matches
    local pending = dev:get_field("__pending_ctrl")
    if pending then
      local is_match = false
      if pending.attr == "switch" and event_data.power ~= nil then
        local p_str = (event_data.power == 1) and "on" or "off"
        is_match = (p_str == pending.expected)
      end
      if is_match then
        local t = dev:get_field("__rollback_timer")
        if t then
          dev.thread:cancel_timer(t)
          dev:set_field("__rollback_timer", nil)
        end
        dev:set_field("__pending_ctrl", nil)
        log.info(string.format("🎯 [PHYSICAL ACK] %s Confirmed %s=%s (Rollback timer disarmed)",
                               tostring(dev.label), pending.attr, pending.expected))
      end
    end

    local handler = DEVICE_TELEMETRY_HANDLERS[d_cls] or DEVICE_TELEMETRY_HANDLERS["switch"]
    handler(dev, event_data)
  end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 기기 락 변경 이벤트 핸들러 (CH6 Server Push)
-- ═══════════════════════════════════════════════════════════════════════════
function TelemetryHandler.handle_devices_updated_event(driver, event_data)
  log.info("🔔 [DEVICES UPDATED] Gateway reports device list updated. Click 'Add' on Child Device Manager to sync.")
end

return TelemetryHandler


