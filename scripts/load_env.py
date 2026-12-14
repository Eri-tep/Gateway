# ============================================================================
# load_env.py: PlatformIO Pre-Script for Auto-Loading .env & OS Environment Vars
# Priority: OS environment (os.environ) > .env file > empty string ("")
# ============================================================================

import os

Import("env")


def _parse_dotenv(dotenv_path):
    parsed = {}
    if not os.path.isfile(dotenv_path):
        return parsed
    with open(dotenv_path, "r", encoding="utf-8") as f:
        for raw_line in f:
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, val = line.split("=", 1)
            key = key.strip()
            if key.startswith("export "):
                key = key[len("export "):].strip()
            val = val.strip()
            if len(val) >= 2 and (
                (val[0] == '"' and val[-1] == '"')
                or (val[0] == "'" and val[-1] == "'")
            ):
                val = val[1:-1]
            if key:
                parsed[key] = val
    return parsed


def _inject_build_secrets(scons_env):
    project_dir = scons_env.get("PROJECT_DIR", os.getcwd())
    dotenv_vars = _parse_dotenv(os.path.join(project_dir, ".env"))

    def resolve(var_name):
        if var_name in os.environ:
            return os.environ[var_name]
        return dotenv_vars.get(var_name, "")

    secret_macros = [
        ("WIFI_SSID", "GW_WIFI_SSID"),
        ("WIFI_PASSWORD", "GW_WIFI_PASS"),
        ("OTA_PASSWORD", "GW_OTA_PASS"),
        ("EMERGENCY_AP_PASS", "GW_EMERGENCY_AP_PASS"),
        ("DEFAULT_TELNET_PASS", "GW_TELNET_PASS"),
    ]

    pio_env = scons_env.get("PIOENV", "")
    required_keys = [env_key for _, env_key in secret_macros]
    if pio_env == "m5stack-atoms3-ota":
        required_keys.append("GW_OTA_HOST")

    missing = [k for k in required_keys if not resolve(k)]
    if missing:
        print(f"\n[ENV FATAL] Missing required secrets: {', '.join(missing)}")
        print("  Configure them in OS environment variables or .env (see .env.example).\n")
        scons_env.Exit(1)

    defines = []
    for macro_name, env_key in secret_macros:
        defines.append((macro_name, scons_env.StringifyMacro(resolve(env_key))))

    scons_env.Append(CPPDEFINES=defines)

    if pio_env == "m5stack-atoms3-ota":
        ota_host = resolve("GW_OTA_HOST")
        ota_pass = resolve("GW_OTA_PASS")
        if not scons_env.get("UPLOAD_PORT"):
            scons_env.Replace(UPLOAD_PORT=ota_host)
        scons_env.Append(UPLOAD_FLAGS=[f"--auth={ota_pass}"])

    source_hint = ".env + OS env" if dotenv_vars else "OS env"
    print(f"[ENV] Verified & injected {len(secret_macros)}/{len(secret_macros)} firmware secrets ({source_hint})")


_inject_build_secrets(env)
