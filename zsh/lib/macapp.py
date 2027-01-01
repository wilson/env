"""macOS application bundle discovery, identification, and verification.

Shared implementation behind the `app-list` and `app-check` zsh autoload functions.
Stdlib-only; invoked via `uv run --no-project python`.
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
from collections.abc import Iterable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

LSREGISTER = Path(
    "/System/Library/Frameworks/CoreServices.framework"
    "/Frameworks/LaunchServices.framework/Support/lsregister"
)
LSREGISTER_PATH_RE = re.compile(
    r"^\s*path:\s*(.+?)(?:\s*\(0x[0-9a-fA-F]+\))?\s*$"
)
ORIGIN_LABELS = {
    "store": "App Store (MAS receipt)",
    "store-ios": "App Store (iOS wrapped)",
    "system": "Apple System",
    "direct": "Direct / Non-Store",
    "direct-ios": "Direct (iOS wrapped)",
}


@dataclass(frozen=True)
class BundleInfo:
    path: Path
    real_path: Path
    name: str
    bundle_id: str
    version: str
    build: str
    min_os: str
    layout: str
    origin: str
    receipt_path: Path | None

    @property
    def is_store(self) -> bool:
        return self.origin in ("store", "store-ios")

    @property
    def is_system(self) -> bool:
        return self.origin == "system"

    @property
    def origin_label(self) -> str:
        return ORIGIN_LABELS[self.origin]

    @property
    def full_version(self) -> str:
        if self.version and self.build and self.version != self.build:
            return f"{self.version} ({self.build})"
        return self.version or self.build or "unknown"

    def to_dict(self, sig: CodeSignInfo | None = None) -> dict[str, object]:
        out: dict[str, object] = {
            "name": self.name,
            "bundle_id": self.bundle_id,
            "version": self.version or self.build,
            "layout": self.layout,
            "origin": self.origin,
            "is_store": self.is_store,
            "path": str(self.path),
        }
        if sig is not None:
            out["authority"] = list(sig.authorities)
            out["team_id"] = sig.team_id
            out["signature"] = sig.signature
        return out


@dataclass(frozen=True)
class CodeSignInfo:
    ok: bool
    returncode: int
    identifier: str
    fmt: str
    team_id: str | None
    authorities: tuple[str, ...]
    signed_time: str
    flags: str
    signature: str | None
    raw: str


def ansi_palette(enabled: bool) -> dict[str, str]:
    if not enabled:
        return dict.fromkeys(("b", "c", "g", "r", "y", "d", "0"), "")
    return {
        "b": "\033[1m",
        "c": "\033[36m",
        "g": "\033[32m",
        "r": "\033[31m",
        "y": "\033[33m",
        "d": "\033[2m",
        "0": "\033[0m",
    }


def require_cmd(name: str) -> str:
    found = shutil.which(name)
    if not found:
        sys.stderr.write(f"Error: required command '{name}' not found on PATH.\n")
        raise SystemExit(1)
    return found


def run_capture(argv: list[str]) -> tuple[int, str]:
    proc = subprocess.run(
        argv,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
        check=False,
    )
    return proc.returncode, proc.stdout


def scan_apps(roots: Iterable[Path], max_depth: int = 3) -> list[Path]:
    found: list[Path] = []

    def walk(directory: Path, depth: int) -> None:
        if depth > max_depth:
            return
        try:
            with os.scandir(directory) as it:
                for entry in it:
                    try:
                        if not entry.is_dir(follow_symlinks=True):
                            continue
                    except OSError:
                        continue
                    entry_path = Path(entry.path)
                    if entry.name.endswith(".app"):
                        found.append(entry_path)
                    elif depth < max_depth:
                        walk(entry_path, depth + 1)
        except OSError:
            return

    for root in roots:
        if root.is_dir():
            walk(root, 1)
    return found


def query_launchservices() -> list[Path]:
    if not os.access(LSREGISTER, os.X_OK):
        sys.stderr.write(f"Error: lsregister not found at {LSREGISTER}.\n")
        raise SystemExit(1)
    _, out = run_capture([str(LSREGISTER), "-dump"])
    paths: set[str] = set()
    for line in out.splitlines():
        match = LSREGISTER_PATH_RE.match(line)
        if match:
            candidate = match.group(1).rstrip("/")
            if candidate:
                paths.add(candidate)
    return [Path(p) for p in sorted(paths)]


def inspect_bundle(path: Path) -> BundleInfo | None:
    if not path.is_dir():
        return None

    mac_plist = path / "Contents" / "Info.plist"
    wrapped_plist = path / "WrappedBundle" / "Info.plist"
    wrapped_app: Path | None = None

    if mac_plist.is_file():
        layout, plist_path = "macos", mac_plist
    elif wrapped_plist.is_file():
        layout, plist_path, wrapped_app = "ios-wrapped", wrapped_plist, path / "WrappedBundle"
    else:
        cand = next(path.glob("Wrapper/*.app/Info.plist"), None)
        if cand is None or not cand.is_file():
            return None
        layout, plist_path, wrapped_app = "ios-wrapped", cand, cand.parent

    data: dict[str, object] = {}
    try:
        with plist_path.open("rb") as fh:
            loaded = plistlib.load(fh)
        if isinstance(loaded, dict):
            data = loaded
    except (OSError, plistlib.InvalidFileException, ValueError, TypeError):
        data = {}

    def get_str(*keys: str) -> str:
        for key in keys:
            val = data.get(key)
            if isinstance(val, (str, int, float)) and str(val).strip():
                return str(val).strip()
        return ""

    real_path = path.resolve()
    receipt_path: Path | None = None
    if layout == "macos" and (path / "Contents" / "_MASReceipt" / "receipt").is_file():
        origin = "store"
        receipt_path = path / "Contents" / "_MASReceipt" / "receipt"
    elif layout == "ios-wrapped":
        itunes_meta = path / "Wrapper" / "iTunesMetadata.plist"
        has_sc = bool(wrapped_app and (wrapped_app / "SC_Info").is_dir())
        if itunes_meta.is_file() or has_sc:
            origin = "store-ios"
            if itunes_meta.is_file():
                receipt_path = itunes_meta
        else:
            origin = "direct-ios"
    elif str(real_path).startswith("/System/"):
        origin = "system"
    else:
        origin = "direct"

    min_key = "MinimumOSVersion" if layout == "ios-wrapped" else "LSMinimumSystemVersion"
    return BundleInfo(
        path=path,
        real_path=real_path,
        name=get_str("CFBundleDisplayName", "CFBundleName") or path.stem,
        bundle_id=get_str("CFBundleIdentifier"),
        version=get_str("CFBundleShortVersionString"),
        build=get_str("CFBundleVersion"),
        min_os=get_str(min_key),
        layout=layout,
        origin=origin,
        receipt_path=receipt_path,
    )


def inspect_codesign(path: Path, codesign_bin: str) -> CodeSignInfo:
    rc, out = run_capture([codesign_bin, "-dvv", "--", str(path)])
    identifier = ""
    fmt = ""
    team_id: str | None = None
    authorities: list[str] = []
    signed_time = ""
    flags = ""
    signature: str | None = None

    for line in out.splitlines():
        if line.startswith("Identifier="):
            identifier = line.split("=", 1)[1]
        elif line.startswith("Format="):
            fmt = line.split("=", 1)[1]
        elif line.startswith("TeamIdentifier="):
            val = line.split("=", 1)[1]
            if val != "not set":
                team_id = val
        elif line.startswith("Authority="):
            authorities.append(line.split("=", 1)[1])
        elif line.startswith("Timestamp=") or (line.startswith("Signed Time=") and not signed_time):
            signed_time = line.split("=", 1)[1]
        elif line.startswith("Signature="):
            signature = line.split("=", 1)[1]
        elif line.startswith("CodeDirectory") and "flags=" in line:
            flags = line.split("flags=", 1)[1].split(" ", 1)[0]

    if rc != 0 and not authorities and not signature:
        signature = "unsigned"

    return CodeSignInfo(
        ok=(rc == 0),
        returncode=rc,
        identifier=identifier,
        fmt=fmt,
        team_id=team_id,
        authorities=tuple(authorities),
        signed_time=signed_time,
        flags=flags,
        signature=signature,
        raw=out,
    )


def default_roots(include_system: bool) -> list[Path]:
    roots = [Path("/Applications"), Path.home() / "Applications"]
    if include_system:
        roots.append(Path("/System/Applications"))
    return [r for r in roots if r.is_dir()]


def print_indented(text: str, prefix: str) -> None:
    for line in text.splitlines():
        if line:
            print(f"{prefix}{line}")


def cmd_list(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="app-list",
        description=(
            "List macOS and wrapped iOS application bundles. Multiple terms are "
            "combined with logical AND; no terms lists all matching applications."
        ),
    )
    parser.add_argument(
        "-s", "--store", action="store_true",
        help="Only show App Store applications (MAS receipt or wrapped iOS Store app)",
    )
    parser.add_argument(
        "-S", "--system", action="store_true",
        help="Include /System/Applications in the default filesystem scan",
    )
    parser.add_argument(
        "--signed", action="store_true",
        help="Inspect matched bundles with codesign for signing authority and team ID",
    )
    parser.add_argument(
        "--services", action="store_true",
        help="Query LaunchServices (lsregister -dump) instead of scanning /Applications",
    )
    fmt = parser.add_mutually_exclusive_group()
    fmt.add_argument("-p", "--paths", action="store_true", help="Print matching bundle paths only")
    fmt.add_argument("-j", "--json", action="store_true", help="Print matching entries as NDJSON")
    parser.add_argument("terms", nargs="*", metavar="term", help="Case-insensitive substring filter")
    args = parser.parse_args(argv)

    codesign_bin = require_cmd("codesign") if args.signed else ""
    candidates = query_launchservices() if args.services else scan_apps(default_roots(args.system))
    terms = [t.lower() for t in args.terms]

    seen: set[str] = set()
    bundles: list[BundleInfo] = []
    for cand in candidates:
        key = str(cand)
        if key in seen:
            continue
        seen.add(key)
        info = inspect_bundle(cand)
        if info is None or (args.store and not info.is_store):
            continue
        haystack = "\n".join((info.name, info.bundle_id, str(info.path), info.origin)).lower()
        if all(t in haystack for t in terms):
            bundles.append(info)

    if not bundles:
        if sys.stdout.isatty() and sys.stderr.isatty():
            sys.stderr.write("No matching applications found.\n")
        return 1

    bundles.sort(key=lambda b: (b.name.lower(), str(b.path).lower()))

    sigs: list[CodeSignInfo | None]
    if args.signed:
        with ThreadPoolExecutor(max_workers=8) as pool:
            sigs = list(pool.map(lambda b: inspect_codesign(b.path, codesign_bin), bundles))
    else:
        sigs = [None] * len(bundles)

    if args.paths:
        print("\n".join(str(b.path) for b in bundles))
    elif args.json:
        print("\n".join(json.dumps(b.to_dict(s), ensure_ascii=False) for b, s in zip(bundles, sigs)))
    else:
        c = ansi_palette(sys.stdout.isatty() and not os.environ.get("NO_COLOR"))
        blocks: list[str] = []
        for b, sig in zip(bundles, sigs):
            oc = c["g"] if b.is_store else (c["y"] if b.is_system else c["c"])
            ver = f" {b.version or b.build}" if (b.version or b.build) else ""
            bid = f"  {c['d']}{b.bundle_id}{c['0']}" if b.bundle_id else ""
            lines = [f"{c['b']}{b.name}{c['0']}{ver} {oc}[{b.origin}]{c['0']}{bid}", f"  {b.path}"]
            if sig is not None:
                signer = sig.authorities[0] if sig.authorities else (sig.signature or "unknown")
                team = f" (team: {sig.team_id})" if sig.team_id else ""
                lines.append(f"  {c['d']}signed: {signer}{team}{c['0']}")
            blocks.append("\n".join(lines))
        print("\n\n".join(blocks))
    return 0


def resolve_target(raw_target: str) -> Path:
    stripped = raw_target.rstrip("/")
    if not stripped:
        sys.stderr.write("Error: application path or name must not be empty.\n")
        raise SystemExit(2)

    direct = Path(stripped)
    if "/" in stripped or direct.exists():
        return direct

    query_l = stripped.lower()
    query_base_l = query_l.removesuffix(".app")
    exact: list[Path] = []
    substr: list[Path] = []

    for cand in scan_apps(default_roots(include_system=True)):
        info = inspect_bundle(cand)
        if info is None:
            continue
        base_l = cand.name.lower()
        stem_l = cand.stem.lower()
        if base_l == query_l or stem_l == query_base_l:
            exact.append(cand)
        elif query_l in "\n".join((info.name, info.bundle_id, str(cand))).lower():
            substr.append(cand)

    matches = sorted(exact or substr, key=lambda p: str(p).lower())
    if not matches:
        sys.stderr.write(
            f"Error: application '{stripped}' not found in /Applications, "
            "~/Applications, or /System/Applications.\n"
        )
        raise SystemExit(1)
    if len(matches) > 1:
        sys.stderr.write(f"Error: ambiguous application name '{stripped}' ({len(matches)} matches):\n")
        for m in matches:
            sys.stderr.write(f"  {m}\n")
        raise SystemExit(1)
    return matches[0]


def cmd_check(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="app-check",
        description=(
            "Inspect and verify a macOS (.app) or wrapped iOS application bundle. "
            "Pass a bundle path or an unambiguous app name searched in "
            "/Applications, ~/Applications, and /System/Applications."
        ),
    )
    parser.add_argument(
        "-d", "--distribution", action="store_true",
        help="Run syspolicy_check distribution even on App Store / Apple System bundles",
    )
    parser.add_argument(
        "-r", "--receipt", action="store_true",
        help="Dump App Store receipt (DER ASN.1) or wrapped iOS iTunesMetadata.plist",
    )
    parser.add_argument("target", metavar="app-path-or-name", help="Bundle path or app name")
    args = parser.parse_args(argv)

    codesign_bin = require_cmd("codesign")
    spctl_bin = require_cmd("spctl")

    app_path = resolve_target(args.target)
    if not app_path.is_dir():
        sys.stderr.write(f"Error: '{app_path}' does not exist or is not a directory.\n")
        return 1

    info = inspect_bundle(app_path)
    if info is None:
        sys.stderr.write(
            f"Error: '{app_path}' is not a valid macOS or wrapped iOS application bundle (no Info.plist).\n"
        )
        return 1

    c = ansi_palette(sys.stdout.isatty() and not os.environ.get("NO_COLOR"))
    path_display = f"{info.path} -> {info.real_path}" if info.path.is_symlink() else str(info.path)

    print(f"{c['b']}Bundle{c['0']}")
    print(f"  Path:        {path_display}")
    print(f"  Name:        {info.name}")
    print(f"  Bundle ID:   {info.bundle_id or 'unknown'}")
    print(f"  Version:     {info.full_version}")
    print(f"  Layout:      {info.layout}")
    print(f"  Origin:      {info.origin_label}")
    if info.min_os:
        print(f"  Min OS:      {info.min_os}")

    overall_rc = 0

    # Code Signature
    sig = inspect_codesign(info.path, codesign_bin)
    verify_rc, verify_out = run_capture(
        [codesign_bin, "--verify", "--deep", "--strict", "--verbose=2", "--", str(info.path)]
    )

    print(f"\n{c['b']}Code Signature{c['0']}")
    if not sig.ok:
        print(f"  Inspect:     {c['r']}FAILED (exit {sig.returncode}){c['0']}")
        print_indented(sig.raw, "    ")
        overall_rc = 1
    else:
        print(f"  Identifier:  {sig.identifier or 'none'}")
        print(f"  Format:      {sig.fmt or 'unknown'}")
        print(f"  Team ID:     {sig.team_id or 'not set'}")
        if sig.flags:
            print(f"  Flags:       {sig.flags}")
        if sig.signature:
            print(f"  Signature:   {sig.signature}")
        if sig.signed_time:
            print(f"  Signed Time: {sig.signed_time}")
        if sig.authorities:
            print(f"  Authority:   {sig.authorities[0]}")
            for auth in sig.authorities[1:]:
                print(f"               {auth}")
        else:
            print("  Authority:   (none)")

    if verify_rc == 0:
        print(f"  Verify:      {c['g']}PASS{c['0']} {c['d']}(--deep --strict){c['0']}")
    else:
        print(f"  Verify:      {c['r']}FAIL (exit {verify_rc}){c['0']}")
        print_indented(verify_out, "    ")
        overall_rc = 1

    # Gatekeeper (spctl)
    sp_rc, sp_out = run_capture(
        [spctl_bin, "--ignore-cache", "--no-cache", "--assess", "--type", "execute", "-vv", "--", str(info.path)]
    )
    print(f"\n{c['b']}Gatekeeper (spctl){c['0']}")
    if sp_rc == 0:
        print(f"  Assessment:  {c['g']}PASS{c['0']}")
    else:
        print(f"  Assessment:  {c['r']}FAIL (exit {sp_rc}){c['0']}")
        overall_rc = 1
    print_indented(sp_out, "  ")

    # Distribution Policy (syspolicy_check)
    print(f"\n{c['b']}Distribution Policy (syspolicy_check){c['0']}")
    if not args.distribution and (info.is_store or info.is_system):
        print(
            f"  {c['d']}Skipped for {info.origin_label} bundle "
            f"(targets non-Store Developer ID apps; pass --distribution to force).{c['0']}"
        )
    else:
        sysp_bin = shutil.which("syspolicy_check")
        if not sysp_bin:
            print(f"  {c['y']}syspolicy_check not found on PATH (requires macOS 14+).{c['0']}")
            if args.distribution:
                overall_rc = 1
        else:
            sysp_rc, sysp_out = run_capture([sysp_bin, "distribution", "--", str(info.path)])
            if sysp_rc == 0:
                print(f"  Result:      {c['g']}PASS{c['0']}")
            else:
                print(f"  Result:      {c['r']}FAIL (exit {sysp_rc}){c['0']}")
                overall_rc = 1
            print_indented(sysp_out, "  ")

    # Optional App Store Receipt / Store Metadata Dump
    if args.receipt:
        print(f"\n{c['b']}App Store Receipt / Metadata{c['0']}", flush=True)
        if info.receipt_path is None:
            print(f"  {c['d']}No App Store receipt or iTunesMetadata.plist found in this bundle.{c['0']}")
        elif info.layout == "macos":
            openssl_bin = require_cmd("openssl")
            subprocess.run([openssl_bin, "asn1parse", "-inform", "DER", "-in", str(info.receipt_path)], check=False)
        else:
            plutil_bin = require_cmd("plutil")
            subprocess.run([plutil_bin, "-p", "--", str(info.receipt_path)], check=False)

    return overall_rc


def main(argv: list[str]) -> int:
    if sys.platform != "darwin":
        sys.stderr.write("Error: macapp tools are only supported on macOS.\n")
        return 1
    if not argv or argv[0] not in ("list", "check"):
        sys.stderr.write("Usage: macapp.py {list|check} [args...]\n")
        return 2
    subcmd, rest = argv[0], argv[1:]
    return cmd_list(rest) if subcmd == "list" else cmd_check(rest)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
