#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = [
#     "requests",
#     "pyyaml",
# ]
# ///
"""Dump Home Assistant automations from the REST API.

Credentials are read from SECRETS_FILE (.sh file).
The user picks an output format:

    json -> /data/conf/haos/automation/*.json
    yaml -> /data/conf/haos/automation/*.yaml
    md   -> /data/conf/vuepress-hope/src/haos/*.md

Run with:  uv run /data/scripts/haos/get_configs_automation.py [json|yaml|md]
"""

import json
import re
import sys
from pathlib import Path

import requests
import yaml

SECRETS_FILE = Path("/data/conf/haos/init.sh")
DATA_DIR = Path("/data/conf/haos/automation")
DOCS_DIR = Path("/data/conf/vuepress-hope/src/haos")
TIMEOUT = 15

FORMATS = ("json", "yaml", "md")

EXPORT_RE = re.compile(r"""^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$""")


def load_secrets(path: Path) -> dict[str, str]:
    """Parse simple KEY=value / export KEY="value" lines."""
    if not path.is_file():
        sys.exit(f"secrets file not found: {path}")

    env: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = EXPORT_RE.match(line)
        if not m:
            continue
        key, value = m.group(1), m.group(2).strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        env[key] = value
    return env


def slugify(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_")


def choose_format() -> str:
    """Return a format from argv, or prompt the user to pick one."""
    if len(sys.argv) > 1:
        fmt = sys.argv[1].lower().lstrip(".")
        if fmt not in FORMATS:
            sys.exit(f"unknown format {sys.argv[1]!r}; pick one of {', '.join(FORMATS)}")
        return fmt

    targets = {
        "json": f"{DATA_DIR}/*.json",
        "yaml": f"{DATA_DIR}/*.yaml",
        "md": f"{DOCS_DIR}/*.md",
    }
    print("Select output format:")
    for i, fmt in enumerate(FORMATS, 1):
        print(f"  {i}) {fmt:4s} -> {targets[fmt]}")

    while True:
        try:
            answer = input(f"choice [1-{len(FORMATS)}]: ").strip().lower()
        except (EOFError, KeyboardInterrupt):
            print()
            sys.exit(1)
        if answer.isdigit() and 1 <= int(answer) <= len(FORMATS):
            return FORMATS[int(answer) - 1]
        answer = answer.lstrip(".")
        if answer in FORMATS:
            return answer
        print("invalid choice, try again")


def dump_yaml(config: dict) -> str:
    return yaml.safe_dump(
        config,
        allow_unicode=True,
        default_flow_style=False,
        sort_keys=False,
    )


def write_output(fmt: str, config: dict) -> Path:
    aid = str(config.get("id", ""))
    alias = config.get("alias") or aid

    if fmt == "json":
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        target = DATA_DIR / f"{slugify(alias) or aid}.json"
        target.write_text(
            json.dumps(config, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        return target

    if fmt == "yaml":
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        target = DATA_DIR / f"{slugify(alias) or aid}.yaml"
        target.write_text(dump_yaml(config), encoding="utf-8")
        return target

    # md: filename is the raw automation id, body wraps the YAML in a fence
    DOCS_DIR.mkdir(parents=True, exist_ok=True)
    target = DOCS_DIR / f"{aid}.md"
    body = f"# {alias}\n\n```yaml\n{dump_yaml(config)}```\n"
    target.write_text(body, encoding="utf-8")
    return target


def main() -> int:
    fmt = choose_format()

    env = load_secrets(SECRETS_FILE)
    try:
        token = env["HAOS_TOKEN"]
        host = env["HAOS_HOST"].rstrip("/")
    except KeyError as exc:
        sys.exit(f"missing {exc.args[0]} in {SECRETS_FILE}")

    session = requests.Session()
    session.headers.update(
        {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        }
    )

    resp = session.get(f"{host}/api/config", timeout=TIMEOUT)
    resp.raise_for_status()
    cfg = resp.json()
    print(f"{cfg.get('location_name')} (HA {cfg.get('version')}) @ {host}")

    resp = session.get(f"{host}/api/states", timeout=TIMEOUT)
    resp.raise_for_status()
    automations = [
        s for s in resp.json() if s["entity_id"].startswith("automation.")
    ]
    if not automations:
        sys.exit("no automations found")

    saved = skipped = 0
    for state in automations:
        aid = state["attributes"].get("id")
        if not aid:
            # YAML-defined automations have no numeric id and cannot be
            # read back through /api/config/automation/config/.
            print(f"skip (no id): {state['entity_id']}", file=sys.stderr)
            skipped += 1
            continue

        resp = session.get(
            f"{host}/api/config/automation/config/{aid}", timeout=TIMEOUT
        )
        resp.raise_for_status()

        target = write_output(fmt, resp.json())
        print(f"saved: {target}")
        saved += 1

    print(f"done: {saved} saved, {skipped} skipped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
