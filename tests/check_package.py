# SPDX-License-Identifier: MIT OR Apache-2.0
"""Check the checked-in observations on any host. No network or ND device."""
from __future__ import annotations

import csv
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
NAMES = {"softnd.dll", "nd-transport.exe", "f5-target.exe"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(value):
    return bool(re.fullmatch("[0-9a-f]{64}", value))


def check_assets(target):
    src = ROOT / "manifests" / f"windows-x64-{target}.json"
    body = json.loads(src.read_text(encoding="utf-8"))
    require(body["schema"] == 1, f"{src.name} schema")
    require(body["target"] == f"x86_64-pc-windows-{target}", f"{src.name} target")
    require(set(body["sources"]) == {"nvmeof-windows-nd", "softnd"}, "source pins")
    for name, commit in body["sources"].items():
        require(re.fullmatch("[0-9a-f]{40}", commit), f"invalid revision for {name}")
    hashes = {a["name"]: a["sha256"] for a in body["assets"]}
    require(len(body["assets"]) == 3 and set(hashes) == NAMES, "asset list")
    require(all(digest(h) for h in hashes.values()), "invalid SHA-256")
    return hashes


def check_log():
    text = (ROOT / "evidence" / "loopback.log").read_text(encoding="utf-8")
    script = (ROOT / "scripts" / "try-softnd.ps1").read_bytes()
    require(script.startswith(b"\xef\xbb\xbf"), "PowerShell BOM")
    require(hashlib.sha256(script).hexdigest() in text, "different demo script")
    sections = re.split(r"^\[run (\w+)\]$", text, flags=re.MULTILINE)
    runs = dict(zip(sections[1::2], sections[2::2]))
    require(set(runs) == {"gnu", "msvc", "powershell51"}, "three measured runs")
    with (ROOT / "evidence" / "loopback.csv").open(encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle))
    require(len(rows) == 3 and {r["variant"] for r in rows} == set(runs), "run variants")
    for row in rows:
        name = row["variant"]
        log = runs[name]
        pins = check_assets("gnu" if name == "gnu" else "msvc")
        for filename, checksum in pins.items():
            require(f"asset={filename} sha256={checksum}" in log, f"{name} {filename}")
        require(row["provider"] == "softnd", f"{name} provider")
        require(f"target=listening on 127.0.0.1:{row['port']}" in log, f"{name} port")
        require(len(re.findall(r"^end pid=\d+ exit=0$", log, re.M)) == 3, f"{name} exits")
        require(log.count("provider=softnd transport=networkdirect-v2") == 2, "NDv2 paths")
        require("Temporary image removed." in log, "namespace cleanup")
        require("PASS SoftND F5 128 MiB" in log, "end-of-run receipt")
        counts = {"writes": 2048, "reads": 2048, "flushes": 2, "bytes": 134217728,
                  "windows": 4099, "rdma_reads": 2050, "rdma_writes": 2049}
        for key, value in counts.items():
            require(int(row[key]) == value and f"{key}={value}" in log, f"{name} {key}")
        for key in ("write_us", "flush_us", "read_us"):
            require(int(row[key]) > 0 and f"{key}={row[key]}" in log, f"{name} {key}")
        sha = row["independent_sha256"]
        require(digest(sha) and f"Get-FileHash bytes=134217728 sha256={sha}" in log, "host SHA")
        for key in ("input_sha256", "readback_sha256", "disk_sha256"):
            require(row[key] == sha and f"{key}={sha}" in log, f"{name} {key}")


def check_links():
    count = 0
    for path in sorted(ROOT.rglob("*.md")):
        body = path.read_text(encoding="utf-8")
        require(body.startswith("<!-- SPDX-License-Identifier: MIT OR Apache-2.0 -->"), path.name)
        for ref in re.findall(r"\]\(([^)]+)\)", body):
            local = ref.split("#")[0]
            if local and not local.startswith("https://"):
                target = (path.parent / local).resolve()
                require(ROOT in target.parents and target.is_file(), f"{path.name}: {ref}")
                count += 1
    return count


if __name__ == "__main__":
    check_log()
    print(f"PASS 3 recorded F5 runs, 2 manifests, script hash and BOM, {check_links()} local links.")
