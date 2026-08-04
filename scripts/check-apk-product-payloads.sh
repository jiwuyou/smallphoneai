#!/usr/bin/env sh
set -eu

root="${1:-/root/projects/smallphoneai}"
assets_dir="${SMALLPHONEAI_APK_ASSETS_DIR:-$root/openhouseai-app/app/src/main/assets}"
payload_dir="${SMALLPHONEAI_APK_PRODUCT_PAYLOAD_DIR:-$root/openhouseai-app/app/src/main/assets/openhouse/product-payloads}"
service_manager_payload_arch="${SMALLPHONEAI_SERVICE_MANAGER_PAYLOAD_ARCH:-aarch64}"
cc_connect_payload_arch="${SMALLPHONEAI_CC_CONNECT_PAYLOAD_ARCH:-aarch64}"
missing=0

fail() {
  printf 'FAIL %s\n' "$*"
  missing=1
}

ok() {
  printf 'OK   %s\n' "$*"
}

archive_contains() {
  archive="$1"
  pattern="$2"
  list_file="$(mktemp "${TMPDIR:-/tmp}/smallphoneai-payload-list.XXXXXX")"
  case "$archive" in
    *.tar) tar -tf "$archive" ;;
    *) tar -tzf "$archive" ;;
  esac | sed 's#^\./##' > "$list_file"
  grep -Eq "$pattern" "$list_file"
  status=$?
  rm -f "$list_file"
  return "$status"
}

archive_rejects() {
  archive="$1"
  pattern="$2"
  list_file="$(mktemp "${TMPDIR:-/tmp}/smallphoneai-payload-list.XXXXXX")"
  case "$archive" in
    *.tar) tar -tf "$archive" ;;
    *) tar -tzf "$archive" ;;
  esac | sed 's#^\./##' > "$list_file"
  if grep -Eq "$pattern" "$list_file"; then
    rm -f "$list_file"
    return 1
  fi
  rm -f "$list_file"
  return 0
}

archive_rejects_i() {
  archive="$1"
  pattern="$2"
  list_file="$(mktemp "${TMPDIR:-/tmp}/smallphoneai-payload-list.XXXXXX")"
  case "$archive" in
    *.tar) tar -tf "$archive" ;;
    *) tar -tzf "$archive" ;;
  esac | sed 's#^\./##' > "$list_file"
  if grep -Eiq "$pattern" "$list_file"; then
    rm -f "$list_file"
    return 1
  fi
  rm -f "$list_file"
  return 0
}

archive_contains_executable() {
  archive="$1"
  pattern="$2"

  case "$archive" in
    *.tar) tar -tvf "$archive" ;;
    *) tar -tzvf "$archive" ;;
  esac | awk -v pattern="$pattern" '
    {
      mode = $1
      name = $0
      sub(/^[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+/, "", name)
      sub(/^\.\//, "", name)
      if (substr(mode, 1, 1) == "-" && mode ~ /x/ && name ~ pattern) {
        found = 1
      }
    }
    END { exit(found ? 0 : 1) }
  '
}

archive_file_contains_text() {
  archive="$1"
  path="$2"
  pattern="$3"
  tmp_file="$(mktemp "${TMPDIR:-/tmp}/smallphoneai-payload-file.XXXXXX")"

  if ! case "$archive" in
    *.tar) tar -xOf "$archive" "$path" ;;
    *) tar -xOzf "$archive" "$path" ;;
  esac > "$tmp_file" 2>/dev/null; then
    rm -f "$tmp_file"
    return 1
  fi
  grep -Fq -- "$pattern" "$tmp_file"
  status=$?
  rm -f "$tmp_file"
  return "$status"
}

archive_file_rejects_text() {
  archive="$1"
  path="$2"
  pattern="$3"
  tmp_file="$(mktemp "${TMPDIR:-/tmp}/smallphoneai-payload-file.XXXXXX")"

  if ! case "$archive" in
    *.tar) tar -xOf "$archive" "$path" ;;
    *) tar -xOzf "$archive" "$path" ;;
  esac > "$tmp_file" 2>/dev/null; then
    rm -f "$tmp_file"
    return 1
  fi
  if grep -Fq -- "$pattern" "$tmp_file"; then
    rm -f "$tmp_file"
    return 1
  fi
  rm -f "$tmp_file"
  return 0
}

archive_file_payload_block_rejects_line() {
  archive="$1"
  path="$2"
  rejected="$3"

  case "$archive" in
    *.tar) tar -xOf "$archive" "$path" ;;
    *) tar -xOzf "$archive" "$path" ;;
  esac | awk -v rejected="$rejected" '
    /payload = \{/ { in_payload = 1 }
    in_payload && $0 == rejected { found = 1 }
    in_payload && /^with open\(out_path,/ { in_payload = 0 }
    END { exit(found ? 1 : 0) }
  '
}

archive_executable_matches_arch() {
  archive="$1"
  executable="$2"
  expected_arch="$3"

  command -v file >/dev/null 2>&1 || return 0
  tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/smallphoneai-payload-bin.XXXXXX")"
  case "$archive" in
    *.tar) tar -xf "$archive" -C "$tmp_dir" "./$executable" ;;
    *) tar -xzf "$archive" -C "$tmp_dir" "./$executable" ;;
  esac
  description="$(file "$tmp_dir/$executable" 2>/dev/null || true)"
  rm -rf "$tmp_dir"

  case "$expected_arch" in
    aarch64|arm64)
      printf '%s\n' "$description" | grep -Eq 'ARM aarch64|aarch64'
      ;;
    x86_64|amd64)
      printf '%s\n' "$description" | grep -Eq 'x86-64|x86_64'
      ;;
    *)
      return 1
      ;;
  esac
}

archive_executable_contains_text() {
  archive="$1"
  executable="$2"
  pattern="$3"

  command -v strings >/dev/null 2>&1 || return 1
  tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/smallphoneai-payload-bin.XXXXXX")"
  case "$archive" in
    *.tar) tar -xf "$archive" -C "$tmp_dir" "./$executable" ;;
    *) tar -xzf "$archive" -C "$tmp_dir" "./$executable" ;;
  esac
  LC_ALL=C strings "$tmp_dir/$executable" 2>/dev/null | grep -Fq "$pattern"
  status=$?
  rm -rf "$tmp_dir"
  return "$status"
}

payload_executable_pattern() {
  case "$1" in
    service-manager)
      printf '^service-manager$'
      ;;
    openhouse-connect)
      printf '^cc-connect$'
      ;;
    *)
      return 1
      ;;
  esac
}

payload_executable_description() {
  case "$1" in
    service-manager)
      printf 'service-manager at service-manager'
      ;;
    openhouse-connect)
      printf 'cc-connect at cc-connect'
      ;;
    *)
      return 1
      ;;
  esac
}

check_payload() {
  name="$1"
  archive="$payload_dir/$2"
  payload_name="${3:-}"
  required_pattern=""
  required_description=""

  if [ ! -s "$archive" ]; then
    fail "missing APK product payload archive: ${archive#$root/}"
    return
  fi

  if ! case "$archive" in
    *.tar) tar -tf "$archive" >/dev/null 2>&1 ;;
    *) tar -tzf "$archive" >/dev/null 2>&1 ;;
  esac; then
    fail "invalid tar APK product payload: ${archive#$root/}"
    return
  fi

  if archive_contains "$archive" '(^|/)scripts/install\.sh$'; then
    ok "$name payload contains scripts/install.sh"
  else
    fail "$name payload missing scripts/install.sh"
  fi

  if archive_contains "$archive" '(^|/)scripts/check\.sh$'; then
    ok "$name payload contains scripts/check.sh"
  else
    fail "$name payload missing scripts/check.sh"
  fi

  if required_pattern="$(payload_executable_pattern "$payload_name")"; then
    required_description="$(payload_executable_description "$payload_name")"
    if archive_contains_executable "$archive" "$required_pattern"; then
      ok "$name payload contains executable $required_description"
    else
      fail "$name payload missing executable $required_description"
    fi
  fi

  if [ "$payload_name" = "service-manager" ]; then
    if archive_executable_matches_arch "$archive" "service-manager" "$service_manager_payload_arch"; then
      ok "$name payload executable is $service_manager_payload_arch"
    else
      fail "$name payload executable must be $service_manager_payload_arch"
    fi
    if archive_executable_contains_text "$archive" "service-manager" "service-manager.repair"; then
      ok "$name payload executable supports service-manager repair hook marker"
    else
      fail "$name payload executable missing service-manager repair hook marker"
    fi
    if archive_executable_contains_text "$archive" "service-manager" "RepairHook"; then
      ok "$name payload executable supports RepairHook schema"
    else
      fail "$name payload executable missing RepairHook schema support"
    fi
  fi
  if [ "$payload_name" = "openhouse-connect" ]; then
    if archive_executable_matches_arch "$archive" "cc-connect" "$cc_connect_payload_arch"; then
      ok "$name payload executable is $cc_connect_payload_arch"
    else
      fail "$name payload executable must be $cc_connect_payload_arch"
    fi
  fi

  if archive_rejects "$archive" '(^|/)\.git(/|$)'; then
    ok "$name payload excludes .git metadata"
  else
    fail "$name payload must not bundle .git metadata"
  fi

  if archive_rejects "$archive" '(^|/)(target|dist|\.gocache|\.gomodcache|\.gopath)(/|$)'; then
    ok "$name payload excludes build/cache directories"
  else
    fail "$name payload must not bundle build/cache directories"
  fi

  if [ "$payload_name" = "smallphone" ]; then
    if archive_contains "$archive" '(^|/)generic-mini-phone-beta/scripts/static-server\.cjs$'; then
      ok "$name payload contains beta Node static-server.cjs"
    else
      fail "$name payload missing beta Node static-server.cjs"
    fi
    if archive_file_contains_text "$archive" "./scripts/register-service.sh" '"SmallPhone beta frontend (static, served by Node)"' \
      && archive_file_contains_text "$archive" "./scripts/register-service.sh" '"node", "scripts/static-server.cjs"' \
      && archive_file_contains_text "$archive" "./scripts/register-service.sh" '["SMALLPHONE_CLOUDCLI_BIN", "CLOUDCLI_BIN"]' \
      && archive_file_contains_text "$archive" "./scripts/register-service.sh" '"/root/.npm-global/bin/cloudcli"' \
      && archive_file_contains_text "$archive" "./scripts/register-service.sh" '"WORKSPACES_ROOT": os.environ.get("WORKSPACES_ROOT") or "/root"' \
      && archive_file_contains_text "$archive" "./scripts/register-service.sh" '"DATABASE_PATH": os.environ.get("DATABASE_PATH") or "/root/.cloudcli/openhouse-auth.db"'; then
      ok "$name payload registers beta frontend with Node and resolves npm-global cloudcli workspace env"
    else
      fail "$name payload register-service.sh must use Node beta frontend, npm-global cloudcli resolution, and CloudCLI workspace env"
    fi
    if archive_file_rejects_text "$archive" "./scripts/register-service.sh" '"SmallPhone beta frontend (static, served by python http.server)"' \
      && archive_file_rejects_text "$archive" "./scripts/register-service.sh" '["node", "/usr/local/bin/cloudcli", "start"'; then
      ok "$name payload rejects legacy beta/python and hardcoded /usr/local/bin/cloudcli registration"
    else
      fail "$name payload must not register beta via python or hardcode /usr/local/bin/cloudcli"
    fi
  fi

  if [ "$payload_name" = "hermes" ]; then
    if archive_contains "$archive" '(^|/)scripts/start-hermes-webui\.sh$'; then
      ok "$name payload contains scripts/start-hermes-webui.sh"
    else
      fail "$name payload missing scripts/start-hermes-webui.sh"
    fi
    if archive_contains "$archive" '(^|/)scripts/repair-hermes-webui\.sh$'; then
      ok "$name payload contains scripts/repair-hermes-webui.sh"
    else
      fail "$name payload missing scripts/repair-hermes-webui.sh"
    fi
    if archive_contains "$archive" '(^|/)scripts/snapshot-hermes-webui\.sh$'; then
      ok "$name payload contains scripts/snapshot-hermes-webui.sh"
    else
      fail "$name payload missing scripts/snapshot-hermes-webui.sh"
    fi
    if archive_contains_executable "$archive" '^scripts/start-hermes-webui[.]sh$'; then
      ok "$name payload start-hermes-webui.sh is executable"
    else
      fail "$name payload start-hermes-webui.sh must be executable"
    fi
    if archive_contains_executable "$archive" '^scripts/repair-hermes-webui[.]sh$'; then
      ok "$name payload repair-hermes-webui.sh is executable"
    else
      fail "$name payload repair-hermes-webui.sh must be executable"
    fi
    if archive_contains_executable "$archive" '^scripts/snapshot-hermes-webui[.]sh$'; then
      ok "$name payload snapshot-hermes-webui.sh is executable"
    else
      fail "$name payload snapshot-hermes-webui.sh must be executable"
    fi
    if archive_contains "$archive" '(^|/)scripts/install-upstream\.sh$'; then
      ok "$name payload contains scripts/install-upstream.sh"
    else
      fail "$name payload missing scripts/install-upstream.sh"
    fi
    if archive_contains "$archive" '(^|/)offline/wheelhouse/.+[.]whl$'; then
      ok "$name payload contains non-empty offline/wheelhouse"
    else
      fail "$name payload offline/wheelhouse must contain at least one .whl"
    fi
    if archive_contains "$archive" '(^|/)offline/wheelhouse/pip-.+[.]whl$' \
      && archive_contains "$archive" '(^|/)offline/wheelhouse/setuptools-.+[.]whl$' \
      && archive_contains "$archive" '(^|/)offline/wheelhouse/wheel-.+[.]whl$'; then
      ok "$name payload contains pip/setuptools/wheel bootstrap wheels"
    else
      fail "$name payload offline/wheelhouse must contain pip/setuptools/wheel wheels"
    fi
    if archive_contains "$archive" '(^|/)offline/wheelhouse/.+-cp312-.+[.]whl$'; then
      ok "$name payload contains Python 3.12 native wheels"
    else
      fail "$name payload offline/wheelhouse must contain Python 3.12 native wheels"
    fi
    if archive_rejects "$archive" '(^|/)offline/wheelhouse/.+-cp313-.+[.]whl$'; then
      ok "$name payload excludes Python 3.13-only native wheels"
    else
      fail "$name payload offline/wheelhouse must target Python 3.12, not cp313"
    fi
    if archive_contains "$archive" '(^|/)offline/constraints[.]txt$'; then
      ok "$name payload contains offline/constraints.txt"
    else
      fail "$name payload missing offline/constraints.txt"
    fi
    if archive_rejects_i "$archive" '(^|/)(ms-playwright|playwright|playwright-core|chromium|chrome-linux|chrome-win|chrome-mac|[.]local-browsers)(/|$)|(^|/)[^/]*(playwright|chromium)[^/]*[.](zip|tar|tgz|gz|whl|deb|so|bin|exe)$'; then
      ok "$name payload excludes Playwright/Chromium browser artifacts"
    else
      fail "$name payload must not bundle Playwright/Chromium browser artifacts"
    fi
    if archive_file_contains_text "$archive" "./scripts/install.sh" "OPENHOUSE_HERMES_OFFLINE" \
      && archive_file_contains_text "$archive" "./scripts/install.sh" "HERMES_SKIP_APT" \
      && archive_file_contains_text "$archive" "./scripts/install.sh" "HERMES_OFFLINE_WHEELHOUSE" \
      && archive_file_contains_text "$archive" "./scripts/install.sh" "HERMES_OFFLINE_CONSTRAINTS" \
      && archive_file_contains_text "$archive" "./scripts/install.sh" "--offline"; then
      ok "$name payload install.sh defaults to the offline APK contract"
    else
      fail "$name payload install.sh must default to offline mode with bundled wheelhouse/constraints and skip apt"
    fi
    if archive_file_contains_text "$archive" "./scripts/install-upstream.sh" "--no-index" \
      && archive_file_contains_text "$archive" "./scripts/install-upstream.sh" "--find-links" \
      && archive_file_contains_text "$archive" "./scripts/install-upstream.sh" "HERMES_OFFLINE_WHEELHOUSE" \
      && archive_file_contains_text "$archive" "./scripts/install-upstream.sh" "HERMES_OFFLINE_CONSTRAINTS" \
      && archive_file_contains_text "$archive" "./scripts/install-upstream.sh" "--without-pip" \
      && archive_file_contains_text "$archive" "./scripts/install-upstream.sh" "bootstrap_offline_pip"; then
      ok "$name payload upstream installer supports offline wheelhouse pip install"
    else
      fail "$name payload upstream installer must support ensurepip-free --no-index/--find-links offline wheelhouse install"
    fi
    if archive_file_contains_text "$archive" "./scripts/install-upstream.sh" "seed_webui_preferences" \
      && archive_file_contains_text "$archive" "./scripts/install-upstream.sh" 'data.setdefault("theme", "light")' \
      && archive_file_contains_text "$archive" "./scripts/install-upstream.sh" 'data.setdefault("language", "zh")'; then
      ok "$name payload upstream installer seeds Hermes light/Chinese defaults"
    else
      fail "$name payload upstream installer must seed Hermes WebUI theme=light and language=zh"
    fi
    if archive_file_contains_text "$archive" "./scripts/register-service.sh" "/api/v1/registry/apply"; then
      ok "$name payload register-service.sh uses service-manager registry API"
    else
      fail "$name payload register-service.sh must call /api/v1/registry/apply"
    fi
    if archive_file_contains_text "$archive" "./scripts/register-service.sh" '"repair":'; then
      ok "$name payload register-service.sh declares service-manager repair hook"
    else
      fail "$name payload register-service.sh must declare service-manager repair hook"
    fi
    if archive_file_contains_text "$archive" "./scripts/register-service.sh" "venv_python," \
      && archive_file_contains_text "$archive" "./scripts/register-service.sh" "server_script,"; then
      ok "$name payload register-service.sh uses real Python server argv"
    else
      fail "$name payload register-service.sh must register venv Python + server.py as service.command"
    fi
    if archive_file_rejects_text "$archive" "./scripts/register-service.sh" "start-hermes-webui.sh"; then
      ok "$name payload register-service.sh does not register Hermes start wrapper"
    else
      fail "$name payload register-service.sh must not register start-hermes-webui.sh as service.command"
    fi
    if archive_file_rejects_text "$archive" "./scripts/register-service.sh" '"./bootstrap.py"'; then
      ok "$name payload register-service.sh does not register bootstrap.py as service.command"
    else
      fail "$name payload register-service.sh must not register bootstrap.py as service.command"
    fi
    if archive_file_contains_text "$archive" "./scripts/start-hermes-webui.sh" "OPENHOUSE_FOREGROUND_START=hermes-webui-v2" \
      && archive_file_contains_text "$archive" "./scripts/start-hermes-webui.sh" 'exec "$venv_python" "$server_path"' \
      && archive_file_rejects_text "$archive" "./scripts/start-hermes-webui.sh" "exec -a"; then
      ok "$name payload start-hermes-webui.sh preserves Python venv argv"
    else
      fail "$name payload start-hermes-webui.sh must exec Python without overriding argv0"
    fi
    if archive_file_rejects_text "$archive" "./scripts/register-service.sh" "/api/v1/services"; then
      ok "$name payload register-service.sh avoids legacy /api/v1/services registration"
    else
      fail "$name payload register-service.sh must not use legacy /api/v1/services registration"
    fi
    if archive_file_payload_block_rejects_line "$archive" "./scripts/register-service.sh" '    "schemaVersion": 1,' \
      && archive_file_payload_block_rejects_line "$archive" "./scripts/register-service.sh" '    "id": "hermes-webui",' \
      && archive_file_payload_block_rejects_line "$archive" "./scripts/register-service.sh" '    "componentId": "hermes-webui",'; then
      ok "$name payload apply body excludes legacy top-level metadata"
    else
      fail "$name payload apply body must only use component/components/services/aiDocs top-level keys"
    fi
  fi
}

check_manifest_entry() {
  name="$1"
  archive_name="$2"
  archive="$payload_dir/$archive_name"
  manifest="$payload_dir/payload-manifest.json"
  legacy_manifest="$payload_dir/manifest.json"
  sha="$(sha256sum "$archive" | awk '{print $1}')"
  size="$(wc -c < "$archive" | tr -d ' ')"

  if grep -Fq "\"archive\": \"$archive_name\"" "$manifest" \
    && grep -Fq "\"sha256\": \"$sha\"" "$manifest" \
    && grep -Fq "\"size\": $size" "$manifest"; then
    ok "$name payload-manifest entry matches archive sha256/size"
  else
    fail "$name payload-manifest entry does not match archive sha256/size"
  fi

  if grep -Fq "\"archive\": \"$archive_name\"" "$legacy_manifest" \
    && grep -Fq "\"sha256\": \"$sha\"" "$legacy_manifest" \
    && grep -Fq "\"size\": $size" "$legacy_manifest"; then
    ok "$name legacy manifest entry matches archive sha256/size"
  else
    fail "$name legacy manifest entry does not match archive sha256/size"
  fi
}

first_existing_payload_archive() {
  for archive_name in "$@"; do
    if [ -s "$payload_dir/$archive_name" ]; then
      printf '%s\n' "$archive_name"
      return 0
    fi
  done
  return 1
}

check_hermes_bootstrap_contract() {
  if ! command -v python3 >/dev/null 2>&1; then
    fail "python3 is required to check Hermes APK bootstrap contract"
    return 0
  fi

  python3 - "$root" "$assets_dir" "$payload_dir" <<'PY'
import hashlib
import json
import re
import subprocess
import sys
import tarfile
from pathlib import Path

root = Path(sys.argv[1])
assets_dir = Path(sys.argv[2])
payload_dir = Path(sys.argv[3])
bootstrap_dir = assets_dir / "smallphoneai" / "bootstrap"
bootstrap_manifest_path = bootstrap_dir / "openhouseai-manifest.json"
bootstrap_sh_path = bootstrap_dir / "bootstrap.sh"
hermes_stage_path = bootstrap_dir / "scripts" / "47-install-hermes.sh"
cloudcli_stage_path = bootstrap_dir / "scripts" / "45-install-claude-code-ui.sh"
maintainer_cloudcli_path = assets_dir / "maintainer" / "install-claude-code-ui.sh"
payload_manifest_path = payload_dir / "payload-manifest.json"
legacy_manifest_path = payload_dir / "manifest.json"
hermes_archive_path = payload_dir / "hermes.tgz"

failures = []


def rel(path):
    try:
        return str(path.relative_to(root))
    except ValueError:
        return str(path)


def ok(message):
    print(f"OK   {message}")


def fail(message):
    print(f"FAIL {message}")
    failures.append(message)


def require_file(path, label):
    if path.is_file():
        ok(f"{label} exists: {rel(path)}")
        return True
    fail(f"missing {label}: {rel(path)}")
    return False


def load_json(path, label):
    if not require_file(path, label):
        return None
    try:
        with path.open("r", encoding="utf-8") as handle:
            data = json.load(handle)
    except Exception as exc:
        fail(f"{label} is not valid JSON: {rel(path)} ({exc})")
        return None
    ok(f"{label} is valid JSON")
    return data


def read_text(path, label):
    if not require_file(path, label):
        return None
    try:
        return path.read_text(encoding="utf-8")
    except Exception as exc:
        fail(f"{label} is not readable as UTF-8: {rel(path)} ({exc})")
        return None


def find_by_id(items, item_id):
    if not isinstance(items, list):
        return None
    for item in items:
        if isinstance(item, dict) and item.get("id") == item_id:
            return item
    return None


def sha256_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def run_bash_syntax(path, label):
    if not path.is_file():
        return
    result = subprocess.run(
        ["bash", "-n", str(path)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if result.returncode == 0:
        ok(f"{label} passes bash -n")
    else:
        detail = result.stderr.strip() or result.stdout.strip()
        fail(f"{label} fails bash -n: {detail}")


def shell_function_body(text, name):
    match = re.search(rf"(?ms)^{re.escape(name)}\(\)\s*\{{\n(?P<body>.*?)^\}}", text)
    return match.group("body") if match else None


def case_branch(body, label):
    lines = body.splitlines()
    for index, line in enumerate(lines):
        if line.strip() == f"{label})":
            collected = []
            for branch_line in lines[index + 1 :]:
                if branch_line.strip() == ";;":
                    return "\n".join(collected)
                collected.append(branch_line)
            return "\n".join(collected)
    return None


def collect_stage_flow_ids(manifest):
    stage_ids = set()
    for group in manifest.get("stageFlow", []):
        if not isinstance(group, dict):
            continue
        stages = group.get("stages", [])
        if isinstance(stages, list):
            stage_ids.update(stage for stage in stages if isinstance(stage, str))
    return stage_ids


def normalized_tar_members(path):
    if not path.is_file():
        fail(f"missing Hermes APK payload archive: {rel(path)}")
        return None
    try:
        with tarfile.open(path, "r:*") as archive:
            members = {
                member.name.lstrip("./"): member
                for member in archive.getmembers()
                if member.name.lstrip("./")
            }
    except Exception as exc:
        fail(f"Hermes APK payload archive is not a valid tar archive: {rel(path)} ({exc})")
        return None
    ok("Hermes APK payload archive is a valid tar archive")
    return members


def archive_has(members, path, label):
    if members is None:
        return
    if path in members:
        ok(label)
    else:
        fail(f"{label.replace('contains', 'missing')}: {path}")


def archive_executable(members, path, label):
    if members is None:
        return
    member = members.get(path)
    if member and member.isfile() and member.mode & 0o111:
        ok(label)
    else:
        fail(f"{label.replace('is executable', 'must be executable')}: {path}")


def archive_has_match(members, pattern, label):
    if members is None:
        return
    regex = re.compile(pattern)
    if any(regex.search(name) for name in members):
        ok(label)
    else:
        fail(label.replace("contains", "missing"))


def archive_rejects_match(members, pattern, label):
    if members is None:
        return
    regex = re.compile(pattern, re.IGNORECASE)
    offender = next((name for name in members if regex.search(name)), None)
    if offender is None:
        ok(label)
    else:
        fail(f"{label.replace('excludes', 'must not contain')}: {offender}")


def archive_read_text(path, member_name, label):
    normalized_name = member_name.lstrip("./")
    try:
        with tarfile.open(path, "r:*") as archive:
            tar_member = next(
                (
                    member
                    for member in archive.getmembers()
                    if member.name.lstrip("./") == normalized_name
                ),
                None,
            )
            member = archive.extractfile(tar_member) if tar_member is not None else None
            if member is None:
                fail(f"missing {label}: {member_name}")
                return None
            return member.read().decode("utf-8")
    except Exception as exc:
        fail(f"{label} is not readable from Hermes APK payload: {member_name} ({exc})")
        return None


def check_manifest_entry(data, key, label, expected_archive, expected_sha, expected_size):
    if data is None:
        return None
    entry = find_by_id(data.get(key), "hermes")
    if entry is None:
        fail(f"{label} missing Hermes entry")
        return None
    ok(f"{label} contains Hermes entry")
    if entry.get("archive") == expected_archive:
        ok(f"{label} Hermes archive is {expected_archive}")
    else:
        fail(f"{label} Hermes archive must be {expected_archive}, got {entry.get('archive')!r}")
    if entry.get("sha256") == expected_sha and entry.get("size") == expected_size:
        ok(f"{label} Hermes sha256/size match {expected_archive}")
    else:
        fail(f"{label} Hermes sha256/size do not match {expected_archive}")
    return entry


bootstrap_manifest = load_json(bootstrap_manifest_path, "bootstrap manifest")
payload_manifest = load_json(payload_manifest_path, "payload manifest")
legacy_manifest = load_json(legacy_manifest_path, "legacy payload manifest")
bootstrap_sh = read_text(bootstrap_sh_path, "bootstrap dispatcher")
hermes_stage = read_text(hermes_stage_path, "Hermes stage script")
cloudcli_stage = read_text(cloudcli_stage_path, "CloudCLI stage script")
maintainer_cloudcli = read_text(maintainer_cloudcli_path, "maintainer CloudCLI script")

runtime_asset_root = "openhouse/product-payloads"
manifest_hermes_asset_path = "openhouse/product-payloads/hermes.tgz"

if bootstrap_manifest is not None:
    install_stage = find_by_id(bootstrap_manifest.get("stages"), "install_hermes")
    if install_stage is None:
        fail("bootstrap manifest missing install_hermes stage")
    else:
        ok("bootstrap manifest declares install_hermes stage")
        action = install_stage.get("action")
        if isinstance(action, dict) and action.get("type") == "bootstrap" and action.get("args") == ["hermes"]:
            ok("install_hermes action dispatches bootstrap hermes")
        else:
            fail(f"install_hermes action must be bootstrap args ['hermes'], got {action!r}")

    if "install_hermes" in collect_stage_flow_ids(bootstrap_manifest):
        ok("bootstrap manifest stageFlow includes install_hermes")
    else:
        fail("bootstrap manifest stageFlow must include install_hermes")

    runtime_payloads = bootstrap_manifest.get("runtimePayloads")
    if isinstance(runtime_payloads, dict):
        runtime_asset_root = runtime_payloads.get("apkAssetRoot", runtime_asset_root)
        manifest_hermes_asset_path = f"{runtime_asset_root}/hermes.tgz"
        if runtime_payloads.get("firstRunSource") == "apk_bundled":
            ok("runtimePayloads firstRunSource is apk_bundled")
        else:
            fail("runtimePayloads firstRunSource must be apk_bundled")
        if runtime_asset_root == "openhouse/product-payloads":
            ok("runtimePayloads apkAssetRoot matches bundled payload asset root")
        else:
            fail(f"runtimePayloads apkAssetRoot must be openhouse/product-payloads, got {runtime_asset_root!r}")
        hermes_payload = find_by_id(runtime_payloads.get("payloads"), "hermes")
        if hermes_payload is None:
            fail("runtimePayloads missing Hermes payload")
        else:
            ok("runtimePayloads contains Hermes payload")
            if hermes_payload.get("apkAssetPath") == manifest_hermes_asset_path:
                ok("runtimePayloads Hermes apkAssetPath points at hermes.tgz")
            else:
                fail(
                    "runtimePayloads Hermes apkAssetPath must be "
                    f"{manifest_hermes_asset_path}, got {hermes_payload.get('apkAssetPath')!r}"
                )
            target_dir = str(hermes_payload.get("targetDir", ""))
            if target_dir == "hermes" or target_dir.endswith("/hermes"):
                ok("runtimePayloads Hermes targetDir ends at hermes")
            else:
                fail(f"runtimePayloads Hermes targetDir must end at hermes, got {target_dir!r}")
    else:
        fail("bootstrap manifest missing runtimePayloads object")

if payload_manifest is not None:
    if payload_manifest.get("assetRoot") == runtime_asset_root:
        ok("payload manifest assetRoot matches bootstrap runtimePayloads")
    else:
        fail(
            "payload manifest assetRoot must match bootstrap runtimePayloads apkAssetRoot, "
            f"got {payload_manifest.get('assetRoot')!r} vs {runtime_asset_root!r}"
        )

if bootstrap_sh is not None:
    run_bash_syntax(bootstrap_sh_path, "bootstrap dispatcher")
    required_body = shell_function_body(bootstrap_sh, "required_stage_scripts")
    main_body = shell_function_body(bootstrap_sh, "main")
    full_install_body = shell_function_body(bootstrap_sh, "run_full_install")

    if required_body is None:
        fail("bootstrap dispatcher missing required_stage_scripts function")
    else:
        branch = case_branch(required_body, "hermes")
        if branch and "47-install-hermes.sh" in branch:
            ok("bootstrap required_stage_scripts maps hermes to 47-install-hermes.sh")
        else:
            fail("bootstrap required_stage_scripts must map hermes to 47-install-hermes.sh")

        for branch_name, description in [
            ("sync-core-stack|post-apk-update|apk-update", "post-APK update"),
            ("repair", "repair"),
        ]:
            branch = case_branch(required_body, branch_name)
            if branch and "47-install-hermes.sh" in branch:
                ok(f"bootstrap required_stage_scripts includes Hermes for {description}")
            else:
                fail(f"bootstrap required_stage_scripts must include 47-install-hermes.sh for {description}")

    if main_body is None:
        fail("bootstrap dispatcher missing main function")
    else:
        branch = case_branch(main_body, "hermes")
        if branch and re.search(r"\brun_stage\s+47-install-hermes\.sh\b", branch):
            ok("bootstrap main dispatcher runs 47-install-hermes.sh for hermes")
        else:
            fail("bootstrap main dispatcher must run 47-install-hermes.sh for hermes")

    if full_install_body is None:
        fail("bootstrap dispatcher missing run_full_install function")
    elif re.search(r"\brun_stage\s+47-install-hermes\.sh\b", full_install_body):
        ok("bootstrap full install includes 47-install-hermes.sh")
    else:
        fail("bootstrap full install must include 47-install-hermes.sh")

    for branch_name, description in [
        ("sync-core-stack|post-apk-update|apk-update", "post-APK update"),
        ("repair", "repair"),
    ]:
        branch = case_branch(main_body, branch_name) if main_body is not None else None
        if branch and re.search(r"\brun_stage\s+47-install-hermes\.sh\b", branch):
            ok(f"bootstrap {description} path includes 47-install-hermes.sh")
        else:
            fail(f"bootstrap {description} path must include 47-install-hermes.sh")

if hermes_stage is not None:
    run_bash_syntax(hermes_stage_path, "Hermes stage script")
    checks = [
        (r"\$payload_root/\$payload_name\.tgz", "Hermes stage script searches .tgz payloads"),
        (r"\bfind_payload_source\s+\"?hermes\"?\b", "Hermes stage script resolves the hermes payload"),
        (r'validate_payload_source "\$source"', "Hermes stage script validates payload contents before install"),
        (r"\brun_hermes_script\s+scripts/install\.sh\s+1\b", "Hermes stage script runs payload scripts/install.sh"),
        (r"\brun_hermes_script\s+scripts/check\.sh\s+1\b", "Hermes stage script runs payload scripts/check.sh"),
        (r"\brun_hermes_script\s+scripts/register-service\.sh\s+0\b", "Hermes stage script runs payload scripts/register-service.sh"),
    ]
    for pattern, message in checks:
        if re.search(pattern, hermes_stage):
            ok(message)
        else:
            fail(f"{message} contract is missing")

for cloudcli_script, cloudcli_label in [
    (cloudcli_stage, "CloudCLI stage script"),
    (maintainer_cloudcli, "maintainer CloudCLI script"),
]:
    if cloudcli_script is None:
        continue
    for token, message in [
        ("patch_cloudcli_workspace_policy", "patches CloudCLI workspace policy"),
        ("seed_cloudcli_default_project", "seeds the default CloudCLI project"),
        ("/root/.cloudcli/openhouse-auth.db", "uses the stable OpenHouse CloudCLI database"),
        ("WORKSPACES_ROOT", "sets CloudCLI workspace root"),
        ("dist-server/server/shared/utils.js", "patches CloudCLI runtime utils.js"),
        ("createProjectPath", "uses CloudCLI project repository API"),
    ]:
        if token in cloudcli_script:
            ok(f"{cloudcli_label} {message}")
        else:
            fail(f"{cloudcli_label} must {message}")

if (payload_dir / "hermes.tar").exists():
    fail("Hermes APK payload must be hermes.tgz, not hermes.tar")
if (payload_dir / "hermes.tar.gz").exists():
    fail("Hermes APK payload must be hermes.tgz, not hermes.tar.gz")

members = normalized_tar_members(hermes_archive_path)
archive_sha = None
archive_size = None
if hermes_archive_path.is_file():
    archive_sha = sha256_file(hermes_archive_path)
    archive_size = hermes_archive_path.stat().st_size
    ok("Hermes APK payload archive is named hermes.tgz")

archive_has(members, "scripts/install.sh", "Hermes APK payload contains scripts/install.sh")
archive_has(members, "scripts/check.sh", "Hermes APK payload contains scripts/check.sh")
archive_has(members, "scripts/register-service.sh", "Hermes APK payload contains scripts/register-service.sh")
archive_has(members, "component-manifest.json", "Hermes APK payload contains component-manifest.json")
archive_has(members, "scripts/component-manifest.json", "Hermes APK payload contains scripts/component-manifest.json")
archive_executable(members, "scripts/install.sh", "Hermes APK payload scripts/install.sh is executable")
archive_executable(members, "scripts/check.sh", "Hermes APK payload scripts/check.sh is executable")
archive_has(members, "scripts/install-upstream.sh", "Hermes APK payload contains scripts/install-upstream.sh")
archive_has(members, "offline/constraints.txt", "Hermes APK payload contains offline/constraints.txt")
archive_has_match(
    members,
    r"^offline/wheelhouse/.+[.]whl$",
    "Hermes APK payload contains non-empty offline/wheelhouse",
)
archive_has_match(
    members,
    r"^offline/wheelhouse/pip-.+[.]whl$",
    "Hermes APK payload contains pip bootstrap wheel",
)
archive_has_match(
    members,
    r"^offline/wheelhouse/setuptools-.+[.]whl$",
    "Hermes APK payload contains setuptools bootstrap wheel",
)
archive_has_match(
    members,
    r"^offline/wheelhouse/wheel-.+[.]whl$",
    "Hermes APK payload contains wheel bootstrap wheel",
)
archive_has_match(
    members,
    r"^offline/wheelhouse/.+-cp312-.+[.]whl$",
    "Hermes APK payload contains Python 3.12 native wheels",
)
archive_rejects_match(
    members,
    r"^offline/wheelhouse/.+-cp313-.+[.]whl$",
    "Hermes APK payload excludes Python 3.13-only native wheels",
)
archive_rejects_match(
    members,
    r"(^|/)(ms-playwright|playwright|playwright-core|chromium|chrome-linux|chrome-win|chrome-mac|[.]local-browsers)(/|$)|(^|/)[^/]*(playwright|chromium)[^/]*[.](zip|tar|tgz|gz|whl|deb|so|bin|exe)$",
    "Hermes APK payload excludes Playwright/Chromium browser artifacts",
)

install_wrapper = archive_read_text(hermes_archive_path, "scripts/install.sh", "Hermes payload install.sh")
install_upstream = archive_read_text(
    hermes_archive_path,
    "scripts/install-upstream.sh",
    "Hermes payload upstream install.sh",
)
if install_wrapper is not None:
    required_wrapper_tokens = [
        "OPENHOUSE_HERMES_OFFLINE",
        "HERMES_SKIP_APT",
        "HERMES_OFFLINE_WHEELHOUSE",
        "HERMES_OFFLINE_CONSTRAINTS",
        "--offline",
    ]
    missing_tokens = [token for token in required_wrapper_tokens if token not in install_wrapper]
    if not missing_tokens:
        ok("Hermes APK payload install.sh defaults to the offline APK contract")
    else:
        fail(f"Hermes APK payload install.sh missing offline contract tokens: {', '.join(missing_tokens)}")
if install_upstream is not None:
    required_upstream_tokens = [
        "--no-index",
        "--find-links",
        "HERMES_OFFLINE_WHEELHOUSE",
        "HERMES_OFFLINE_CONSTRAINTS",
        "--without-pip",
        "bootstrap_offline_pip",
    ]
    missing_tokens = [token for token in required_upstream_tokens if token not in install_upstream]
    if not missing_tokens:
        ok("Hermes APK payload upstream installer supports offline wheelhouse pip install")
    else:
        fail(f"Hermes APK payload upstream installer missing offline pip tokens: {', '.join(missing_tokens)}")
    required_preference_tokens = [
        "seed_webui_preferences",
        'data.setdefault("theme", "light")',
        'data.setdefault("language", "zh")',
    ]
    missing_tokens = [token for token in required_preference_tokens if token not in install_upstream]
    if not missing_tokens:
        ok("Hermes APK payload upstream installer seeds light/Chinese WebUI defaults")
    else:
        fail(f"Hermes APK payload upstream installer missing WebUI preference tokens: {', '.join(missing_tokens)}")

if archive_sha is not None and archive_size is not None:
    entry = check_manifest_entry(
        payload_manifest,
        "payloads",
        "payload manifest",
        "hermes.tgz",
        archive_sha,
        archive_size,
    )
    legacy_entry = check_manifest_entry(
        legacy_manifest,
        "components",
        "legacy payload manifest",
        "hermes.tgz",
        archive_sha,
        archive_size,
    )
    if entry and manifest_hermes_asset_path == f"{runtime_asset_root}/{entry.get('archive')}":
        ok("bootstrap manifest Hermes asset path matches payload manifest archive")
    elif entry:
        fail("bootstrap manifest Hermes asset path does not match payload manifest archive")
    if legacy_entry:
        target_dir = legacy_entry.get("targetDir")
        if target_dir == "hermes":
            ok("legacy payload manifest Hermes targetDir is hermes")
        else:
            fail(f"legacy payload manifest Hermes targetDir must be hermes, got {target_dir!r}")

if failures:
    print(f"FAIL Hermes APK bootstrap contract found {len(failures)} issue(s)")
    sys.exit(1)

print("OK   Hermes APK bootstrap contract is consistent")
PY
}

if [ -d "$payload_dir" ]; then
  ok "APK product payload directory exists: ${payload_dir#$root/}"
else
  fail "missing APK product payload directory: ${payload_dir#$root/}"
fi

check_payload "service-manager" "service-manager.tar" "service-manager"
check_payload "cc-connect/openhouse-connect" "openhouse-connect.tar" "openhouse-connect"
check_payload "SmallPhone" "smallphone.tar" "smallphone"
if [ -s "$payload_dir/hermes.tar.gz" ]; then
  fail "Hermes payload must not use .tar.gz as an APK asset name; use hermes.tgz to avoid Android .gz asset remapping"
fi
if [ -s "$payload_dir/hermes.tar" ]; then
  fail "Hermes payload must not be named hermes.tar; use hermes.tgz for gzip-compressed content"
fi
hermes_archive="$(first_existing_payload_archive "hermes.tgz" || true)"
if [ -n "$hermes_archive" ]; then
  check_payload "Hermes" "$hermes_archive" "hermes"
fi

check_manifest_entry "service-manager" "service-manager.tar"
check_manifest_entry "cc-connect/openhouse-connect" "openhouse-connect.tar"
check_manifest_entry "SmallPhone" "smallphone.tar"
if [ -n "$hermes_archive" ]; then
  check_manifest_entry "Hermes" "$hermes_archive"
fi

if ! check_hermes_bootstrap_contract; then
  missing=1
fi

exit "$missing"
