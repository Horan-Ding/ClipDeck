#!/usr/bin/env python3
"""Re-sign the existing iPhone 0.2.0 (3) app with three short-lived offline profiles.

This script does not compile, install, launch, create credentials or contact an
account service. It uses one existing Keychain identity; no private key is read
or exported. Device identifiers and decoded profiles remain in process memory.
"""
from __future__ import annotations

import argparse
import base64
from datetime import datetime, timedelta, timezone
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile


TEAM = "DWC76J37VD"
VERSION = "0.2.0"
BUILD = "3"
BASE_ID = "dev.xiaotie.autofilldemo"
DEVICECTL = Path("/Applications/Xcode.app/Contents/Developer/usr/bin/devicectl")
PROJECT = Path(__file__).resolve().parents[1]
TARGETS = (
    ("provider", BASE_ID + ".provider", Path("PlugIns/XiaotieTextProvider.appex"), PROJECT / "Extension/Provider.entitlements"),
    ("keyboard", BASE_ID + ".keyboard", Path("PlugIns/XiaotieKeyboard.appex"), PROJECT / "Keyboard/Keyboard.entitlements"),
    ("host", BASE_ID, Path("."), PROJECT / "App/App.entitlements"),
)


class SafetyError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SafetyError(message)


def run(arguments: list[str], stage: str) -> bytes:
    result = subprocess.run(arguments, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
    if result.returncode:
        # CoreDevice and security errors may contain unique device identifiers.
        # Never echo raw command output or a subprocess exception into a report.
        raise SafetyError(f"{stage} failed (exit {result.returncode}); raw tool output was not recorded")
    return result.stdout


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(block)
    return value.hexdigest()


def read_plist(path: Path, stage: str) -> dict:
    require(path.is_file() and not path.is_symlink(), stage + ": expected a regular plist file")
    try:
        value = plistlib.loads(path.read_bytes())
    except Exception:
        raise SafetyError(stage + ": invalid plist") from None
    require(isinstance(value, dict), stage + ": expected a plist dictionary")
    return value


def pem_blocks(data: bytes) -> list[bytes]:
    return re.findall(rb"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", data, flags=re.DOTALL)


def pem_der(data: bytes) -> bytes:
    body = data.replace(b"-----BEGIN CERTIFICATE-----", b"").replace(b"-----END CERTIFICATE-----", b"")
    return base64.b64decode(b"".join(body.split()), validate=True)


def verified_profile(path: Path) -> dict:
    """Verify CMS content and its Apple signer locally, without account access.

    OpenSSL -noverify skips its separate trust-store evaluation, not the CMS
    signature. Trust is then checked against an exact Apple Root CA present in
    macOS's protected system root store, with network fetching disabled.
    """
    with tempfile.TemporaryDirectory(prefix="xiaotie-profile-public-certs-") as scratch:
        temp = Path(scratch)
        signer = temp / "cms-signer.pem"
        content = run(["/usr/bin/openssl", "smime", "-verify", "-binary", "-inform", "DER", "-in", str(path),
                       "-noverify", "-signer", str(signer)], "Profile CMS signature verification")
        signers = pem_blocks(signer.read_bytes())
        require(len(signers) == 1, "Expected one Apple profile CMS signer")
        subject = run(["/usr/bin/openssl", "x509", "-in", str(signer), "-noout", "-subject", "-nameopt", "RFC2253"], "Profile signer identity").decode("utf-8")
        subject = subject.split("=", 1)[-1].strip()
        require(bool(re.search(r"(?:^|,)CN=Apple iPhone OS Provisioning Profile Signing(?:,|$)", subject))
                and bool(re.search(r"(?:^|,)O=Apple Inc\.(?:,|$)", subject)), "CMS signer is not Apple's provisioning profile signer")
        all_certificates = pem_blocks(run(["/usr/bin/openssl", "pkcs7", "-inform", "DER", "-in", str(path), "-print_certs"], "Profile public certificate chain"))
        system_certificates = pem_blocks(run(["security", "find-certificate", "-a", "-c", "Apple Root CA", "-p",
                                              "/System/Library/Keychains/SystemRootCertificates.keychain"], "Apple system root lookup"))
        trusted_roots = {pem_der(certificate) for certificate in system_certificates}
        anchors = [certificate for certificate in all_certificates if pem_der(certificate) in trusted_roots]
        require(len(anchors) == 1, "Profile CMS chain has no unique Apple system trust anchor")
        anchor = temp / "apple-system-root.pem"
        anchor.write_bytes(anchors[0] + b"\n")
        chain = ["security", "verify-cert", "-q", "-p", "basic", "-L", "-N", "-R", "offline",
                 "-c", str(signer), "-r", str(anchor)]
        signer_der = pem_der(signers[0])
        anchor_der = pem_der(anchors[0])
        for index, certificate in enumerate(all_certificates):
            if pem_der(certificate) not in (signer_der, anchor_der):
                intermediate = temp / ("public-intermediate-" + str(index) + ".pem")
                intermediate.write_bytes(certificate + b"\n")
                chain.extend(["-c", str(intermediate)])
        run(chain, "Offline Apple profile certificate trust verification")
        try:
            value = plistlib.loads(content)
        except Exception:
            raise SafetyError("A signature-verified profile contains an invalid plist") from None
        require(isinstance(value, dict), "A signature-verified profile is not a dictionary")
        return value


def utc(value: object, label: str) -> datetime:
    require(isinstance(value, datetime), label + ": missing date")
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def device_udid(device_name: str) -> str:
    require(DEVICECTL.is_file(), "CoreDevice tool is unavailable")
    raw = run([str(DEVICECTL), "list", "devices", "--quiet", "--timeout", "20", "--json-output", "-"], "Device discovery")
    try:
        devices = json.loads(raw)["result"]["devices"]
        matches = [device for device in devices
                   if device.get("deviceProperties", {}).get("name") == device_name
                   and device.get("hardwareProperties", {}).get("deviceType") == "iPhone"
                   and device.get("connectionProperties", {}).get("tunnelState") == "connected"]
    except Exception:
        raise SafetyError("Device discovery returned an unexpected structure") from None
    require(len(matches) == 1, "Expected exactly one connected physical iPhone with the requested name")
    selected = matches[0]
    require(selected.get("connectionProperties", {}).get("pairingState") == "paired", "The selected iPhone is not paired")
    value = selected.get("hardwareProperties", {}).get("udid")
    if not isinstance(value, str) or not value:
        identifier = selected.get("identifier")
        require(isinstance(identifier, str) and bool(identifier), "Selected device has no internal CoreDevice identifier")
        raw = run([str(DEVICECTL), "device", "info", "details", "--device", identifier,
                   "--quiet", "--timeout", "20", "--json-output", "-"], "Device identity lookup")
        try:
            details = json.loads(raw)["result"]
            value = details.get("hardwareProperties", {}).get("udid")
            if not value and isinstance(details.get("device"), dict):
                value = details["device"].get("hardwareProperties", {}).get("udid")
        except Exception:
            raise SafetyError("Device identity lookup returned an unexpected structure") from None
    require(isinstance(value, str) and bool(re.fullmatch(r"[A-Fa-f0-9-]{20,64}", value)), "Cannot establish the selected iPhone provisioning identity")
    return value


def allowed_value(desired: object, allowed: object) -> bool:
    """Apple profiles may grant a list of alternatives or a terminal wildcard."""
    if isinstance(desired, list):
        candidates = allowed if isinstance(allowed, list) else [allowed]
        return all(any(allowed_value(item, option) for option in candidates) for item in desired)
    if isinstance(allowed, list):
        return any(allowed_value(desired, item) for item in allowed)
    if isinstance(desired, dict):
        return isinstance(allowed, dict) and all(key in allowed and allowed_value(value, allowed[key]) for key, value in desired.items())
    if isinstance(desired, bool) or isinstance(allowed, bool):
        return type(desired) is bool and type(allowed) is bool and desired == allowed
    if isinstance(desired, str) and isinstance(allowed, str):
        if "*" not in allowed:
            return desired == allowed
        if allowed != "*" and (allowed.count("*") != 1 or not allowed.endswith("*")):
            return False
        return desired.startswith(allowed[:-1])
    return type(desired) is type(allowed) and desired == allowed


def verify_entitlements(desired: dict, allowed: dict, bundle_id: str) -> None:
    require(allowed.get("application-identifier") == TEAM + "." + bundle_id, bundle_id + ": profile App ID must be explicit and exact")
    require(allowed.get("com.apple.developer.team-identifier") == TEAM, bundle_id + ": profile entitlement team differs")
    require(allowed.get("get-task-allow") is True, bundle_id + ": expected a development profile")
    for key, value in desired.items():
        require(key in allowed and allowed_value(value, allowed[key]), bundle_id + ": profile does not authorize entitlement " + key)


def certificate_der(bundle: Path, temp: Path, label: str) -> bytes:
    prefix = temp / (label + "-cert-")
    run(["codesign", "--display", "--extract-certificates=" + str(prefix), str(bundle)], label + " certificate extraction")
    leaf = Path(str(prefix) + "0")
    require(leaf.is_file() and not leaf.is_symlink(), label + ": signing certificate is missing")
    return leaf.read_bytes()


def signed_entitlements(bundle: Path, label: str) -> dict:
    raw = run(["codesign", "--display", "--entitlements", ":-", str(bundle)], label + " signed entitlements")
    try:
        value = plistlib.loads(raw)
    except Exception:
        raise SafetyError(label + ": cannot decode signed entitlements") from None
    require(isinstance(value, dict), label + ": signed entitlements are not a dictionary")
    return value


def manifest(app: Path) -> dict[str, str]:
    result = {}
    for path in sorted(app.rglob("*")):
        require(not path.is_symlink(), "Bundle contains a symlink; refusing an ambiguous file identity")
        if path.is_file():
            result[str(path.relative_to(app))] = digest(path)
    return result


def code_payload_hash(path: Path) -> tuple[str, int]:
    """Compare a thin arm64 Mach-O excluding its signature and size bookkeeping.

    Re-signing can change LC_CODE_SIGNATURE and __LINKEDIT sizes, but must not
    change compiled instructions or the remaining pre-signature payload.
    """
    data = path.read_bytes()
    require(len(data) >= 32, "Executable header is truncated")
    magic, cpu, _, _, count, command_bytes, _, _ = struct.unpack_from("<8I", data)
    require(magic == 0xFEEDFACF and cpu == 0x0100000C, "Expected the existing thin arm64 iPhone executable")
    end = 32 + command_bytes
    require(end <= len(data) and 0 < count < 1024, "Executable load commands are invalid")
    cursor = 32
    signature = None
    linkedit = None
    normalized = bytearray(data)
    for _ in range(count):
        require(cursor + 8 <= end, "Executable load command is truncated")
        command, size = struct.unpack_from("<2I", data, cursor)
        require(size >= 8 and cursor + size <= end, "Executable load command size is invalid")
        if command == 0x1D:
            require(size == 16 and signature is None, "Executable signature command is ambiguous")
            signature = struct.unpack_from("<2I", data, cursor + 8)
            normalized[cursor + 8:cursor + 16] = b"\0" * 8
        elif command == 0x19:
            require(size >= 72, "Executable segment command is truncated")
            if data[cursor + 8:cursor + 24].rstrip(b"\0") == b"__LINKEDIT":
                require(linkedit is None, "Executable has multiple __LINKEDIT segments")
                linkedit = cursor
                normalized[cursor + 32:cursor + 40] = b"\0" * 8
                normalized[cursor + 48:cursor + 56] = b"\0" * 8
        cursor += size
    require(cursor == end and signature is not None and linkedit is not None, "Executable signature structure is unsupported")
    offset, size = signature
    require(offset >= end and size > 0 and offset + size <= len(data), "Executable signature range is invalid")
    require(not any(data[offset + size:]), "Unexpected executable bytes follow its signature")
    return hashlib.sha256(normalized[:offset]).hexdigest(), offset


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--profiles-dir", required=True, type=Path)
    parser.add_argument("--signing-certificate", required=True, help="SHA-1 of the existing local development identity")
    parser.add_argument("--device-name", required=True, help="Exact connected personal iPhone name; used only in memory")
    args = parser.parse_args()
    certificate_sha1 = args.signing_certificate.upper()
    require(bool(re.fullmatch(r"[A-F0-9]{40}", certificate_sha1)), "Signing certificate must be an explicit SHA-1 identity")
    require(args.app.is_dir() and not args.app.is_symlink(), "Input must be the existing signed iPhone app")
    source = args.app.resolve()
    output = args.output.resolve()
    require(source.suffix == ".app" and output.suffix == ".app", "Input and output must be app bundle paths")
    require(output != source and source not in output.parents and output not in source.parents, "Output must be separate from the input app")
    require(not args.output.exists() and not args.output.is_symlink(), "Output already exists; use a fresh destination")
    report_directory = output.parent.parent if output.parent.name == "Payload" else output.parent
    report_path = report_directory / "offline-signing-verification.json"
    require(not report_path.exists(), "Output report already exists; use a fresh destination")
    require(args.profiles_dir.is_dir() and not args.profiles_dir.is_symlink(), "Expected a regular profiles directory")
    profile_paths = sorted(path for path in args.profiles_dir.iterdir() if path.suffix.lower() == ".mobileprovision")
    require(len(profile_paths) == 3 and all(path.is_file() and not path.is_symlink() for path in profile_paths), "Expected exactly three new .mobileprovision files")

    initial_manifest = manifest(source)
    run(["codesign", "--verify", "--strict", "--deep", str(source)], "Existing app signature verification")
    actual_plugins = {path.name for path in (source / "PlugIns").iterdir() if path.suffix == ".appex"}
    require(actual_plugins == {"XiaotieTextProvider.appex", "XiaotieKeyboard.appex"}, "Unexpected embedded extensions")
    resources = source / "PlugIns/XiaotieKeyboard.appex/Pinyin"
    for name in ("dict_pinyin.dat", "LICENSE.libgooglepinyin.txt", "NOTICE.libgooglepinyin.txt", "COPYRIGHT.libgooglepinyin.txt"):
        require((resources / name).is_file() and (resources / name).stat().st_size > 0, "Keyboard dictionary or license resource is missing")

    requested_udid = device_udid(args.device_name)
    identity_output = run(["security", "find-identity", "-v", "-p", "codesigning"], "Existing identity lookup").decode("utf-8", errors="replace")
    require(certificate_sha1 in set(re.findall(r"\b[A-F0-9]{40}\b", identity_output.upper())), "Requested valid Keychain identity was not found")
    now = datetime.now(timezone.utc)
    profiles = {}
    for path in profile_paths:
        profile_bytes = path.read_bytes()
        profile_sha256 = hashlib.sha256(profile_bytes).hexdigest()
        profile = verified_profile(path)
        require(digest(path) == profile_sha256, "An offline profile changed while being decoded")
        grants = profile.get("Entitlements", {})
        require(isinstance(grants, dict), "An offline profile has no entitlement dictionary")
        app_id = grants.get("application-identifier")
        require(isinstance(app_id, str) and app_id.startswith(TEAM + ".") and "*" not in app_id, "Offline profile must authorize an explicit team App ID")
        bundle_id = app_id[len(TEAM) + 1:]
        require(bundle_id in {target[1] for target in TARGETS} and bundle_id not in profiles, "Offline profile mapping is unexpected or duplicated")
        explicit_ppq_values = [dictionary["PPQCheckBypass"] for dictionary in (profile, grants) if "PPQCheckBypass" in dictionary]
        require(all(value is True for value in explicit_ppq_values), bundle_id + ": explicit PPQ flag contradicts offline use")
        require(type(profile.get("TimeToLive")) is int and profile["TimeToLive"] == 7, bundle_id + ": expected TimeToLive of seven days")
        require(isinstance(profile.get("Name"), str) and "offline" in profile["Name"].casefold(), bundle_id + ": profile name does not identify offline provenance")
        require(profile.get("TeamIdentifier") == [TEAM], bundle_id + ": team differs")
        require(profile.get("ApplicationIdentifierPrefix") == [TEAM], bundle_id + ": application prefix differs")
        platforms = profile.get("Platform")
        require(isinstance(platforms, list) and "iOS" in platforms
                and set(platforms) <= {"iOS", "xrOS", "visionOS"},
                bundle_id + ": profile does not support the expected Apple iOS platform family")
        require(profile.get("ProvisionsAllDevices") is not True, bundle_id + ": all-devices profiles are not allowed")
        expiry = utc(profile.get("ExpirationDate"), bundle_id + " expiry")
        created = utc(profile.get("CreationDate"), bundle_id + " creation")
        require(timedelta(0) < expiry - now <= timedelta(days=8), bundle_id + ": expiry is not within the next eight days")
        require(created <= now + timedelta(minutes=5) and expiry - created == timedelta(days=7), bundle_id + ": profile validity must be exactly seven days")
        devices = profile.get("ProvisionedDevices")
        require(isinstance(devices, list) and len(devices) == 1 and devices[0] == requested_udid, bundle_id + ": profile does not exclusively cover the selected iPhone")
        basis = {"cmsSignatureVerified": True, "appleSystemTrustAnchorVerifiedOffline": True,
                 "appleProfilePlatforms": platforms,
                 "cmsTimeToLiveDays": 7, "cmsCreationToExpirationDays": 7,
                 "cmsNameContainsOffline": True, "remainingLifetimeWithinEightDays": True,
                 "explicitPPQFlagPresent": bool(explicit_ppq_values),
                 "explicitPPQFlagValues": explicit_ppq_values,
                 "portalSourceEvidence": "The authorized root workflow selected Apple Developer Offline Yes and downloaded Development - Offline profiles; this script does not independently inspect the portal UI.",
                 "portalUIIndependentlyVerifiedByScript": False}
        profiles[bundle_id] = (path, profile, grants, expiry, profile_bytes, profile_sha256, basis)
    require(len(profiles) == 3, "Missing a target offline profile")

    mutable_paths: set[str] = set()
    signature_directories: list[str] = []
    target_data = []
    created_output = False
    created_report = False
    try:
        with tempfile.TemporaryDirectory(prefix="xiaotie-offline-resign-") as scratch:
            temp = Path(scratch)
            for label, bundle_id, relative, entitlement_path in TARGETS:
                bundle = source / relative
                info = read_plist(bundle / "Info.plist", label + " Info")
                require(info.get("CFBundleIdentifier") == bundle_id, label + ": source bundle identity differs")
                require(info.get("CFBundleShortVersionString") == VERSION and info.get("CFBundleVersion") == BUILD, label + ": expected version 0.2.0 (3)")
                if label != "host":
                    expected_point = "com.apple.keyboard-service" if label == "keyboard" else "com.apple.authentication-services-credential-provider-ui"
                    require(info.get("NSExtension", {}).get("NSExtensionPointIdentifier") == expected_point, label + ": extension point differs")
                executable = info.get("CFBundleExecutable")
                require(isinstance(executable, str) and executable not in ("", ".", "..") and "/" not in executable, label + ": executable name is invalid")
                require((bundle / executable).is_file(), label + ": executable is missing")
                leaf = certificate_der(bundle, temp, "source-" + label)
                require(hashlib.sha1(leaf).hexdigest().upper() == certificate_sha1, label + ": source does not use the requested existing certificate")
                path, profile, grants, expiry, profile_bytes, profile_sha256, basis = profiles[bundle_id]
                certificates = profile.get("DeveloperCertificates")
                require(isinstance(certificates, list) and leaf in certificates, label + ": new profile does not contain the existing certificate DER")
                desired = read_plist(entitlement_path, label + " desired entitlements")
                require("$(" not in repr(desired), label + ": unresolved entitlement substitution")
                desired.update({"application-identifier": TEAM + "." + bundle_id,
                                "com.apple.developer.team-identifier": TEAM,
                                "get-task-allow": True,
                                "keychain-access-groups": [TEAM + "." + bundle_id]})
                verify_entitlements(desired, grants, bundle_id)
                entitlement_file = temp / (label + ".entitlements")
                entitlement_file.write_bytes(plistlib.dumps(desired, sort_keys=True))
                target_data.append({"label": label, "bundle_id": bundle_id, "relative": relative,
                                    "executable": executable, "leaf": leaf, "desired": desired,
                                    "entitlement_source": entitlement_path, "entitlement_source_sha256": digest(entitlement_path),
                                    "entitlement_file": entitlement_file, "source_code": code_payload_hash(bundle / executable),
                                    "profile_path": path, "profile_grants": grants, "expiry": expiry,
                                    "profile_bytes": profile_bytes, "profile_sha256": profile_sha256,
                                    "offline_basis": basis})
                prefix = "" if relative == Path(".") else str(relative) + "/"
                mutable_paths.update({prefix + executable, prefix + "embedded.mobileprovision"})
                signature_directories.append(prefix + "_CodeSignature/")

            output.parent.mkdir(parents=True, exist_ok=True)
            output.mkdir()
            created_output = True
            shutil.copytree(source, output, dirs_exist_ok=True)
            results = []
            for target in target_data:  # Both extensions are signed before host.
                bundle = output / target["relative"]
                (bundle / "embedded.mobileprovision").write_bytes(target["profile_bytes"])
                run(["codesign", "--force", "--sign", certificate_sha1, "--timestamp=none", "--generate-entitlement-der",
                     "--entitlements", str(target["entitlement_file"]), str(bundle)], target["label"] + " offline signing")
                run(["codesign", "--verify", "--strict", str(bundle)], target["label"] + " new signature verification")
                actual = signed_entitlements(bundle, target["label"])
                require(actual == target["desired"], target["label"] + ": signed entitlements differ from desired permissions")
                verify_entitlements(actual, target["profile_grants"], target["bundle_id"])
                require(certificate_der(bundle, temp, "output-" + target["label"]) == target["leaf"], target["label"] + ": output signing certificate changed")
                require(code_payload_hash(bundle / target["executable"]) == target["source_code"], target["label"] + ": compiled code payload changed")
                require(digest(bundle / "embedded.mobileprovision") == target["profile_sha256"], target["label"] + ": embedded profile differs")
                require(digest(target["profile_path"]) == target["profile_sha256"], target["label"] + ": input profile changed")
                require(digest(target["entitlement_source"]) == target["entitlement_source_sha256"], target["label"] + ": desired source entitlements changed")
                results.append({"bundleIdentifier": target["bundle_id"], "version": VERSION, "build": BUILD,
                                "offlineValidationBasis": target["offline_basis"],
                                "explicitPPQFlagPresent": target["offline_basis"]["explicitPPQFlagPresent"],
                                "profileExpiresUTC": target["expiry"].isoformat(),
                                "profileDeviceCount": 1, "selectedPhoneMatchesProfile": True,
                                "existingCertificateDERAuthorized": True, "signatureVerified": True,
                                "signedEntitlementsMatchDesired": True, "signedEntitlementsAuthorizedByProfile": True,
                                "compiledCodePayloadUnchanged": True, "profileSHA256": target["profile_sha256"],
                                "desiredSourceEntitlementsSHA256": target["entitlement_source_sha256"]})
            run(["codesign", "--verify", "--strict", "--deep", str(output)], "Complete output signature verification")
            final_manifest = manifest(output)
            def is_signing_path(name: str) -> bool:
                return name in mutable_paths or any(name.startswith(prefix) for prefix in signature_directories)
            original_payload = {key: value for key, value in initial_manifest.items() if not is_signing_path(key)}
            output_payload = {key: value for key, value in final_manifest.items() if not is_signing_path(key)}
            require(original_payload == output_payload, "A non-signing bundle file changed")
            require(manifest(source) == initial_manifest, "Input app changed during signing")
            require(all(target["expiry"] > datetime.now(timezone.utc) for target in target_data), "An offline profile expired during signing")
            report = {"createdAtUTC": datetime.now(timezone.utc).isoformat(), "team": TEAM,
                      "version": VERSION, "build": BUILD, "signingCertificateSHA1": certificate_sha1,
                      "offlineProfileCount": 3, "onlyCurrentPhoneCovered": True,
                      "explicitPPQFlagPresent": any(target["offline_basis"]["explicitPPQFlagPresent"] for target in target_data),
                      "offlineValidationBasis": "Signature-verified Apple CMS: TimeToLive 7, exact seven-day validity, Offline name, future expiry within eight days; official Offline Yes / Development - Offline portal origin was confirmed by the root workflow, not independently observed by this script.",
                      "deviceIdentifiersRecorded": False, "inputAppUnchanged": True,
                      "nonSigningFilesUnchanged": True, "dictionaryAndLicenseResourcesPresent": True,
                      "compiledLocally": False, "privateKeyExported": False,
                      "installed": False, "launched": False, "accountServiceRequests": False,
                      "outputApp": str(output), "bundles": results}
        with report_path.open("x", encoding="utf-8") as stream:
            created_report = True
            json.dump(report, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
        print(json.dumps({"signed": True, "version": VERSION, "build": BUILD, "bundleCount": 3,
                          "deviceIdentifiersRecorded": False, "report": str(report_path)}, ensure_ascii=False))
        return 0
    except BaseException:
        if created_report and report_path.is_file() and not report_path.is_symlink():
            report_path.unlink()
        if created_output and output.is_dir() and not output.is_symlink():
            shutil.rmtree(output)
        raise


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except SafetyError as error:
        print("Offline re-signing stopped: " + str(error), file=sys.stderr)
        raise SystemExit(1)
    except KeyboardInterrupt:
        print("Offline re-signing interrupted; incomplete output was removed", file=sys.stderr)
        raise SystemExit(130)
    except Exception as error:
        print("Offline re-signing stopped: unexpected " + type(error).__name__ + "; no raw tool output recorded", file=sys.stderr)
        raise SystemExit(1)
