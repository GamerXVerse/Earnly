#!/bin/sh
set -eu

[ "${CI_XCODEBUILD_ACTION:-}" = archive ] || exit 0
[ "${CI_XCODEBUILD_EXIT_CODE:-0}" = 0 ] || exit 0
: "${CI_ARCHIVE_PATH:?Successful archive action did not provide CI_ARCHIVE_PATH}"

exec /usr/bin/python3 - "$CI_ARCHIVE_PATH" <<'PYTHON'
import plistlib
import re
import subprocess
import sys
from pathlib import Path


def read_bundle(bundle, display_name):
    with (bundle / "Info.plist").open("rb") as file:
        info = plistlib.load(file)

    for key in (
        "CFBundleDisplayName",
        "CFBundleIdentifier",
        "CFBundleName",
        "CFBundleExecutable",
        "CFBundleVersion",
        "CFBundleShortVersionString",
    ):
        value = info.get(key)
        if not isinstance(value, str) or not value.strip() or "$(" in value or "${" in value:
            raise ValueError(f"{bundle.name}: {key} is missing, blank, or unresolved")

    if info["CFBundleDisplayName"] != display_name:
        raise ValueError(f"{bundle.name}: CFBundleDisplayName must be {display_name!r}")
    if not (bundle / info["CFBundleExecutable"]).is_file():
        raise ValueError(f"{bundle.name}: CFBundleExecutable does not name an embedded binary")
    return info


def verify_entitlements(bundle, bundle_id, *, group, app_attest=None):
    subprocess.run(
        ["/usr/bin/codesign", "--verify", "--strict", str(bundle)],
        check=True, capture_output=True,
    )
    result = subprocess.run(
        ["/usr/bin/codesign", "--display", "--entitlements", "-", "--xml", str(bundle)],
        check=True, capture_output=True,
    )
    entitlements = plistlib.loads(result.stdout)
    if entitlements.get("com.apple.developer.family-controls") is not True:
        raise ValueError(f"{bundle.name}: Family Controls entitlement is missing")
    expected_groups = ["group.com.earnly-testing-secure.app"] if group else []
    if entitlements.get("com.apple.security.application-groups", []) != expected_groups:
        raise ValueError(f"{bundle.name}: unexpected App Groups entitlement")
    if entitlements.get("com.apple.developer.devicecheck.appattest-environment") != app_attest:
        raise ValueError(f"{bundle.name}: unexpected App Attest environment")
    signed_id = entitlements.get("application-identifier", "")
    if not signed_id.endswith("." + bundle_id):
        raise ValueError(f"{bundle.name}: signed application identifier does not match the bundle")


app = Path(sys.argv[1]) / "Products" / "Applications" / "Earnly.app"
extensions = (
    ("DeviceActivityMonitor", "Earnly Activity Monitor",
     "com.apple.deviceactivity.monitor-extension", "EarnlyActivityMonitor"),
    ("ShieldConfiguration", "Earnly Shield Configuration",
     "com.apple.ManagedSettingsUI.shield-configuration-service", "EarnlyShieldConfiguration"),
    ("ShieldAction", "Earnly Shield Action",
     "com.apple.ManagedSettings.shield-action-service", "EarnlyShieldAction"),
)
try:
    host = read_bundle(app, "Earnly")
    if host["CFBundleIdentifier"] != "com.earnly-testing-secure.app":
        raise ValueError("Earnly.app: unexpected production bundle identifier")
    if host.get("EarnlyPracticeBackendURL") != "https://earnly-integration.vercel.app":
        raise ValueError("Earnly.app: production practice backend URL is missing or incorrect")
    forbidden = re.compile(
        rb"GROQ_API_KEY|UPSTASH_REDIS_REST_TOKEN|EARNLY_RATE_LIMIT_SALT|gsk_[A-Za-z0-9_-]{32,}"
    )
    for artifact in app.rglob("*"):
        if artifact.is_file() and forbidden.search(artifact.read_bytes()):
            raise ValueError(f"{artifact.name}: server credential marker found in app contents")
    verify_entitlements(app, host["CFBundleIdentifier"], group=True, app_attest="production")
    for suffix, display_name, point, principal_class in extensions:
        target = f"Earnly{suffix}"
        bundle = app / "PlugIns" / f"{target}.appex"
        info = read_bundle(bundle, display_name)
        for key, expected in (
            ("CFBundleIdentifier", f"{host['CFBundleIdentifier']}.{suffix}"),
            ("CFBundleVersion", host["CFBundleVersion"]),
            ("CFBundleShortVersionString", host["CFBundleShortVersionString"]),
        ):
            if info[key] != expected:
                raise ValueError(f"{bundle.name}: {key} must be {expected!r}, got {info[key]!r}")

        verify_entitlements(bundle, info["CFBundleIdentifier"], group=suffix != "ShieldAction")
        declaration = info.get("NSExtension")
        if not isinstance(declaration, dict):
            raise ValueError(f"{bundle.name}: NSExtension dictionary is missing")
        for key, expected in (
            ("NSExtensionPointIdentifier", point),
            ("NSExtensionPrincipalClass", f"{target}.{principal_class}"),
        ):
            if declaration.get(key) != expected:
                raise ValueError(f"{bundle.name}: NSExtension.{key} must be {expected!r}")
except subprocess.CalledProcessError as error:
    sys.exit(f"Archive signature validation failed for {Path(error.cmd[-1]).name}.")
except (OSError, plistlib.InvalidFileException, ValueError) as error:
    sys.exit(f"Archive validation failed: {error}")

print("Verified the production backend URL, signed entitlements, bundle metadata, and credential exclusion.")
PYTHON
