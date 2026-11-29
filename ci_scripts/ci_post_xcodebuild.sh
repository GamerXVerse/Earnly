#!/bin/sh
set -eu

[ "${CI_XCODEBUILD_ACTION:-}" = archive ] || exit 0
[ "${CI_XCODEBUILD_EXIT_CODE:-0}" = 0 ] || exit 0
: "${CI_ARCHIVE_PATH:?Successful archive action did not provide CI_ARCHIVE_PATH}"

exec /usr/bin/python3 - "$CI_ARCHIVE_PATH" <<'PYTHON'
import os
import plistlib
import re
import subprocess
import sys
import tempfile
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


def verify_entitlements(bundle, bundle_id, *, group, app_attest, cloud_archive, distribution, signing_team=None):
    requirement = f'identifier "{bundle_id}"'
    if distribution:
        requirement = "anchor apple generic and " + requirement
    subprocess.run(
        ["/usr/bin/codesign", "--verify", "--strict", "-R=" + requirement, str(bundle)],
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

    signed_id = entitlements.get("application-identifier")
    if signed_id is None and cloud_archive:
        # Cloud archives with CODE_SIGN_IDENTITY=- before exporting the provisioned IPA.
        details = subprocess.run(
            ["/usr/bin/codesign", "--display", "--verbose=2", str(bundle)],
            check=True, capture_output=True, text=True,
        )
        if "Signature=adhoc" in details.stderr.splitlines():
            return
    if not isinstance(signed_id, str) or not signed_id.endswith("." + bundle_id):
        raise ValueError(f"{bundle.name}: signed application identifier does not match the bundle")
    if distribution:
        team = entitlements.get("com.apple.developer.team-identifier")
        if not isinstance(team, str) or not team or (signing_team and team != signing_team):
            raise ValueError(f"{bundle.name}: unexpected App Store signing team")
        if signed_id != f"{team}.{bundle_id}":
            raise ValueError(f"{bundle.name}: App Store provisioning identifier does not match its signing team")
        if entitlements.get("get-task-allow", False) is not False:
            raise ValueError(f"{bundle.name}: App Store export allows debugging")
        return team


def exported_app(export, extraction):
    if export.suffix == ".app" and export.is_dir():
        return export
    unpacked = export / "Payload" / "Earnly.app"
    if unpacked.is_dir():
        return unpacked
    ipa = export / "Earnly.ipa" if export.is_dir() else export
    if ipa.suffix != ".ipa" or not ipa.is_file():
        raise ValueError("App Store export does not contain Earnly.ipa or Earnly.app")
    subprocess.run(
        ["/usr/bin/ditto", "-x", "-k", str(ipa), str(extraction)],
        check=True, capture_output=True,
    )
    return extraction / "Payload" / "Earnly.app"


extensions = (
    ("DeviceActivityMonitor", "Earnly Activity Monitor",
     "com.apple.deviceactivity.monitor-extension", "EarnlyActivityMonitor"),
    ("ShieldConfiguration", "Earnly Shield Configuration",
     "com.apple.ManagedSettingsUI.shield-configuration-service", "EarnlyShieldConfiguration"),
    ("ShieldAction", "Earnly Shield Action",
     "com.apple.ManagedSettings.shield-action-service", "EarnlyShieldAction"),
)
def verify_products(app, *, cloud_archive=False, distribution=False):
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
    signing_team = verify_entitlements(
        app, host["CFBundleIdentifier"], group=True, app_attest="production",
        cloud_archive=cloud_archive, distribution=distribution,
    )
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

        verify_entitlements(bundle, info["CFBundleIdentifier"], group=suffix != "ShieldAction", app_attest=None,
                            cloud_archive=cloud_archive, distribution=distribution, signing_team=signing_team)
        declaration = info.get("NSExtension")
        if not isinstance(declaration, dict):
            raise ValueError(f"{bundle.name}: NSExtension dictionary is missing")
        for key, expected in (
            ("NSExtensionPointIdentifier", point),
            ("NSExtensionPrincipalClass", f"{target}.{principal_class}"),
        ):
            if declaration.get(key) != expected:
                raise ValueError(f"{bundle.name}: NSExtension.{key} must be {expected!r}")
    return host["CFBundleVersion"], host["CFBundleShortVersionString"]


try:
    cloud = os.environ.get("CI_XCODE_CLOUD", "").upper() == "TRUE"
    app = Path(sys.argv[1]) / "Products" / "Applications" / "Earnly.app"
    archive_version = verify_products(app, cloud_archive=cloud)

    if cloud:
        export_path = os.environ.get("CI_APP_STORE_SIGNED_APP_PATH")
        build_number = os.environ.get("CI_BUILD_NUMBER")
        if not export_path or not build_number:
            raise ValueError("Xcode Cloud did not provide the App Store export path and build number")
        with tempfile.TemporaryDirectory(prefix="earnly-app-store-") as extraction:
            export = exported_app(Path(export_path), Path(extraction))
            # Cloud assigns its build number during export, after creating the archive.
            if verify_products(export, distribution=True) != (build_number, archive_version[1]):
                raise ValueError("App Store export version does not match the Cloud build number and archive marketing version")
        print("Verified the App Store export’s provisioning identifiers and signed capabilities.")
except subprocess.CalledProcessError as error:
    sys.exit(f"Archive validation failed running {Path(error.cmd[0]).name} for {Path(error.cmd[-1]).name}.")
except (OSError, plistlib.InvalidFileException, ValueError) as error:
    sys.exit(f"Archive validation failed: {error}")

print("Verified the production backend URL, signed entitlements, bundle metadata, and credential exclusion.")
PYTHON
