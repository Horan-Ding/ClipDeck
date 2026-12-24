#!/usr/bin/env python3
"""Sign a newly compiled iPhone app with the three previously approved profiles.

No build, install, launch, download, credential creation or device query occurs.
An existing approval report pins all three profile hashes, including its prior
single-phone verification. Only the new output app and report are created.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import struct
import sys
import tempfile

# Importing helpers must not create a cache or invoke the older script's main.
sys.dont_write_bytecode = True
from resign_offline import (  # noqa: E402
    TEAM, TARGETS, SafetyError, certificate_der, digest, manifest, read_plist,
    require, run, signed_entitlements, utc, verified_profile, verify_entitlements,
)


RESOURCE_NAMES = ("dict_pinyin.dat", "LICENSE.libgooglepinyin.txt", "NOTICE.libgooglepinyin.txt", "COPYRIGHT.libgooglepinyin.txt")


def load_approval(path: Path, certificate_sha1: str) -> tuple[dict[str, dict], str]:
    require(path.is_file() and not path.is_symlink(), "Expected the existing approved profile report")
    before = digest(path)
    try:
        report = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        raise SafetyError("Approved profile report is not valid JSON") from None
    require(isinstance(report, dict), "Approved profile report must be a dictionary")
    require(report.get("team") == TEAM and report.get("signingCertificateSHA1") == certificate_sha1,
            "Approval team or existing signing identity differs")
    require(report.get("offlineProfileCount") == 3 and report.get("onlyCurrentPhoneCovered") is True,
            "Approval does not establish three profiles for the personal iPhone")
    require(report.get("deviceIdentifiersRecorded") is False, "Expected the sanitized approval report")
    rows = report.get("bundles")
    require(isinstance(rows, list) and len(rows) == 3, "Approval must contain three bundle entries")
    expected = {target[1] for target in TARGETS}
    approved: dict[str, dict] = {}
    for row in rows:
        require(isinstance(row, dict), "Invalid approval bundle entry")
        bundle_id = row.get("bundleIdentifier")
        require(bundle_id in expected and bundle_id not in approved, "Unexpected or duplicate approval bundle identity")
        require(row.get("profileDeviceCount") == 1 and row.get("selectedPhoneMatchesProfile") is True,
                "Approval lacks the previous single-phone match")
        require(row.get("existingCertificateDERAuthorized") is True and row.get("signatureVerified") is True,
                "Approval lacks existing-certificate/signature verification")
        require(row.get("signedEntitlementsAuthorizedByProfile") is True and row.get("signedEntitlementsMatchDesired") is True,
                "Approval lacks the original profile permission verification")
        require(isinstance(row.get("profileSHA256"), str) and bool(re.fullmatch(r"[a-f0-9]{64}", row["profileSHA256"])),
                "Approval has no precise profile fingerprint")
        approved[bundle_id] = row
    require(set(approved) == expected and len({row["profileSHA256"] for row in approved.values()}) == 3,
            "Approval profile mappings are incomplete or duplicated")
    require(digest(path) == before, "Approval report changed while being read")
    return approved, before


def macho_fingerprint(path: Path) -> tuple[dict, bool]:
    """Inspect code/data sections, UUID and non-signing load-command metadata.

    Adding an initial signature can add LC_CODE_SIGNATURE and change ncmds,
    sizeofcmds and __LINKEDIT sizes. Those fields are excluded explicitly.
    Symbol/string-table bytes in __LINKEDIT are not separately fingerprinted.
    """
    data = path.read_bytes()
    require(len(data) >= 32, "Executable header is truncated")
    magic, cpu, subtype, file_type, count, command_bytes, flags, reserved = struct.unpack_from("<8I", data)
    require(magic == 0xFEEDFACF and cpu == 0x0100000C, "Expected a thin arm64 iPhone executable")
    end = 32 + command_bytes
    require(end <= len(data) and 0 < count < 4096, "Executable load commands are invalid")
    cursor = 32
    uuid = None
    signature_present = False
    signature_commands = 0
    sections = []
    section_names = set()
    command_hashes = []
    for _ in range(count):
        require(cursor + 8 <= end, "Executable load command is truncated")
        command, size = struct.unpack_from("<2I", data, cursor)
        require(size >= 8 and cursor + size <= end, "Executable load command size is invalid")
        raw = bytearray(data[cursor:cursor + size])
        if command == 0x1D:  # LC_CODE_SIGNATURE: may be newly added by codesign.
            require(size == 16, "Signature command size is invalid")
            signature_commands += 1
            offset, length = struct.unpack_from("<2I", data, cursor + 8)
            if length:
                require(offset >= end and offset + length <= len(data), "Executable signature range is invalid")
                signature_present = True
            cursor += size
            continue
        if command == 0x1B:  # LC_UUID
            require(size == 24 and uuid is None, "Executable UUID is ambiguous")
            uuid = data[cursor + 8:cursor + 24].hex()
        if command == 0x19:  # LC_SEGMENT_64
            require(size >= 72, "Executable segment command is truncated")
            segment = data[cursor + 8:cursor + 24].rstrip(b"\0").decode("ascii")
            nsects = struct.unpack_from("<I", data, cursor + 64)[0]
            require(nsects <= 4096 and size == 72 + nsects * 80, "Executable section list is invalid")
            if segment == "__LINKEDIT":
                raw[32:40] = b"\0" * 8  # vmsize
                raw[48:56] = b"\0" * 8  # filesize
            for index in range(nsects):
                section = cursor + 72 + index * 80
                name = data[section:section + 16].rstrip(b"\0").decode("ascii")
                owner = data[section + 16:section + 32].rstrip(b"\0").decode("ascii")
                address, length = struct.unpack_from("<2Q", data, section + 32)
                offset, alignment, relocation_offset, relocation_count, section_flags, r1, r2, r3 = struct.unpack_from("<8I", data, section + 48)
                require(owner == segment and (owner, name) not in section_names, "Executable section identity is ambiguous")
                section_names.add((owner, name))
                zero_fill = (section_flags & 0xFF) in (0x1, 0xC, 0x12)
                require(zero_fill or length == 0 or (offset >= end and offset + length <= len(data)), "Executable section bytes are outside the file")
                if relocation_count:
                    require(relocation_offset >= end and relocation_offset + relocation_count * 8 <= len(data),
                            "Executable section relocations are outside the file")
                sections.append({"segment": owner, "section": name, "address": address, "size": length,
                                 "offset": offset, "alignment": alignment, "flags": section_flags,
                                 "reserved": [r1, r2, r3], "zeroFill": zero_fill,
                                 "sha256": None if zero_fill else hashlib.sha256(data[offset:offset + length]).hexdigest(),
                                 "relocationOffset": relocation_offset, "relocationCount": relocation_count,
                                 "relocationSHA256": hashlib.sha256(data[relocation_offset:relocation_offset + relocation_count * 8]).hexdigest() if relocation_count else None})
        command_hashes.append(hashlib.sha256(raw).hexdigest())
        cursor += size
    require(cursor == end and uuid is not None and signature_commands <= 1 and bool(sections),
            "Executable UUID/sections/signature structure is unsupported")
    fingerprint = {"cpu": cpu, "subtype": subtype, "fileType": file_type, "flags": flags, "reserved": reserved,
                   "uuid": uuid, "sections": sections, "nonSignatureLoadCommandHashes": command_hashes}
    return fingerprint, signature_present


def json_fingerprint(value: dict) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode("utf-8")).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--profiles-dir", required=True, type=Path)
    parser.add_argument("--signing-certificate", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--approved-profile-report", required=True, type=Path)
    args = parser.parse_args()
    require(bool(re.fullmatch(r"\d+\.\d+\.\d+", args.version)) and bool(re.fullmatch(r"\d+", args.build)), "Version/build must be explicit numeric values")
    certificate_sha1 = args.signing_certificate.upper()
    require(bool(re.fullmatch(r"[A-F0-9]{40}", certificate_sha1)), "Signing identity must be an explicit SHA-1")
    require(args.app.is_dir() and not args.app.is_symlink(), "Input must be an existing compiled app directory")
    source, output = args.app.resolve(), args.output.resolve()
    require(source.suffix == ".app" and output.suffix == ".app", "Input and output must be app bundle paths")
    require(source != output and source not in output.parents and output not in source.parents, "Output must be separate from input")
    require(not args.output.exists() and not args.output.is_symlink(), "Output already exists; use a new path")
    report_dir = output.parent.parent if output.parent.name == "Payload" else output.parent
    report_path = report_dir / "compiled-offline-signing-verification.json"
    require(not report_path.exists() and not report_path.is_symlink(), "Output report already exists; use a new destination")
    require(not args.approved_profile_report.is_symlink(), "Approval report must not be a symlink")
    approval_path = args.approved_profile_report.resolve()
    require(report_path != approval_path and source not in approval_path.parents and output not in approval_path.parents,
            "Approval report must be preserved separately")
    approved, approval_sha256 = load_approval(approval_path, certificate_sha1)
    initial_manifest = manifest(source)
    plugins = source / "PlugIns"
    require(plugins.is_dir() and {p.name for p in plugins.iterdir() if p.suffix == ".appex"} ==
            {"XiaotieTextProvider.appex", "XiaotieKeyboard.appex"}, "Expected exactly the two known extensions")
    dictionary_root = source / "PlugIns/XiaotieKeyboard.appex/Pinyin"
    resource_hashes = {}
    for name in RESOURCE_NAMES:
        path = dictionary_root / name
        require(path.is_file() and path.stat().st_size > 0, "A dictionary or license resource is missing")
        resource_hashes[name] = digest(path)

    identity_output = run(["security", "find-identity", "-v", "-p", "codesigning"], "Existing local identity lookup").decode("utf-8", errors="replace")
    require(certificate_sha1 in set(re.findall(r"\b[A-F0-9]{40}\b", identity_output.upper())), "Requested valid existing Keychain identity was not found")
    require(args.profiles_dir.is_dir() and not args.profiles_dir.is_symlink(), "Expected the approved profiles directory")
    profile_paths = sorted(p for p in args.profiles_dir.iterdir() if p.suffix.lower() == ".mobileprovision")
    require(len(profile_paths) == 3 and all(p.is_file() and not p.is_symlink() for p in profile_paths), "Expected exactly three approved mobileprovision files")
    now = datetime.now(timezone.utc)
    profile_map = {}
    common_devices = None
    common_certificate = None
    for path in profile_paths:
        content = path.read_bytes()
        sha256 = hashlib.sha256(content).hexdigest()
        require(sha256 in {row["profileSHA256"] for row in approved.values()}, "Profile fingerprint is not in the previous approval")
        profile = verified_profile(path)
        require(digest(path) == sha256, "An approved profile changed during verification")
        grants = profile.get("Entitlements")
        require(isinstance(grants, dict), "Approved profile has no entitlement dictionary")
        app_id = grants.get("application-identifier")
        require(isinstance(app_id, str) and app_id.startswith(TEAM + ".") and "*" not in app_id, "Expected an exact explicit App ID")
        bundle_id = app_id[len(TEAM) + 1:]
        require(bundle_id in approved and bundle_id not in profile_map and approved[bundle_id]["profileSHA256"] == sha256,
                "Profile fingerprint does not match its approved bundle mapping")
        require(profile.get("TeamIdentifier") == [TEAM] and profile.get("ApplicationIdentifierPrefix") == [TEAM], "Profile team or application prefix differs")
        platforms = profile.get("Platform")
        require(isinstance(platforms, list) and "iOS" in platforms
                and set(platforms) <= {"iOS", "xrOS", "visionOS"}
                and profile.get("ProvisionsAllDevices") is not True,
                "Expected the previously approved Apple iOS-family development profile")
        require(type(profile.get("TimeToLive")) is int and profile["TimeToLive"] == 7, "Expected the approved seven-day TimeToLive")
        require(isinstance(profile.get("Name"), str) and "offline" in profile["Name"].casefold(), "Expected the approved Offline profile name")
        created = utc(profile.get("CreationDate"), "Profile creation")
        expiry = utc(profile.get("ExpirationDate"), "Profile expiration")
        require(created <= now + timedelta(minutes=5) and expiry - created == timedelta(days=7), "Profile validity is not exactly seven days")
        require(timedelta(0) < expiry - now <= timedelta(days=8), "Approved profile is expired or not short-lived")
        devices = profile.get("ProvisionedDevices")
        require(isinstance(devices, list) and len(devices) == 1 and isinstance(devices[0], str) and bool(devices[0]), "Profile no longer covers exactly one approved device")
        if common_devices is None:
            common_devices = devices
        require(devices == common_devices, "The three approved profiles do not cover the same single device")
        certificates = profile.get("DeveloperCertificates")
        require(isinstance(certificates, list), "Profile has no authorized development certificates")
        matches = {certificate for certificate in certificates if isinstance(certificate, bytes)
                   and hashlib.sha1(certificate).hexdigest().upper() == certificate_sha1}
        require(len(matches) == 1, "Profile does not uniquely authorize the requested certificate")
        leaf = next(iter(matches))
        if common_certificate is None:
            common_certificate = leaf
        require(leaf == common_certificate, "Profile certificate DER differs between targets")
        ppq = [item["PPQCheckBypass"] for item in (profile, grants) if "PPQCheckBypass" in item]
        require(all(value is True for value in ppq), "Explicit profile PPQ flag contradicts approved offline use")
        profile_map[bundle_id] = {"path": path, "bytes": content, "sha256": sha256, "grants": grants,
                                  "expiry": expiry, "certificate": leaf, "explicitPPQFlagPresent": bool(ppq)}
    require(set(profile_map) == set(approved), "The approved profile set is incomplete")

    mutable_files = set()
    signature_directories = []
    targets = []
    output_created = False
    report_created = False
    try:
        with tempfile.TemporaryDirectory(prefix="xiaotie-sign-compiled-") as scratch:
            temp = Path(scratch)
            for label, bundle_id, relative, source_entitlements in TARGETS:
                bundle = source / relative
                info = read_plist(bundle / "Info.plist", label + " Info")
                require(info.get("CFBundleIdentifier") == bundle_id, "Source bundle identity differs")
                require(info.get("CFBundleShortVersionString") == args.version and info.get("CFBundleVersion") == args.build,
                        "Source bundle version/build differs from the requested compiled version")
                if label != "host":
                    point = "com.apple.keyboard-service" if label == "keyboard" else "com.apple.authentication-services-credential-provider-ui"
                    require(info.get("NSExtension", {}).get("NSExtensionPointIdentifier") == point, "Source extension point differs")
                executable = info.get("CFBundleExecutable")
                require(isinstance(executable, str) and executable not in ("", ".", "..") and "/" not in executable, "Invalid executable name")
                require((bundle / executable).is_file(), "Compiled executable is missing")
                fingerprint, has_signature = macho_fingerprint(bundle / executable)
                if has_signature:
                    # The linker can seal a Mach-O even when archive code
                    # signing is disabled. Such a source has no bundle resource
                    # envelope yet; verify the executable rather than requiring
                    # a containing bundle signature that has not been made.
                    signature_target = bundle if (bundle / "_CodeSignature/CodeResources").is_file() else bundle / executable
                    run(["codesign", "--verify", "--strict", str(signature_target)], label + " existing source signature verification")
                profile = profile_map[bundle_id]
                entitlement_sha256 = digest(source_entitlements)
                desired = read_plist(source_entitlements, label + " desired entitlements")
                require(digest(source_entitlements) == entitlement_sha256 and "$(" not in repr(desired), "Desired source entitlements changed or contain unresolved substitutions")
                desired.update({"application-identifier": TEAM + "." + bundle_id, "com.apple.developer.team-identifier": TEAM,
                                "get-task-allow": True, "keychain-access-groups": [TEAM + "." + bundle_id]})
                verify_entitlements(desired, profile["grants"], bundle_id)
                entitlement_file = temp / (label + ".entitlements")
                entitlement_file.write_bytes(plistlib.dumps(desired, sort_keys=True))
                targets.append({"label": label, "id": bundle_id, "relative": relative, "executable": executable,
                                "fingerprint": fingerprint, "sourceSigned": has_signature, "desired": desired,
                                "entitlementFile": entitlement_file, "entitlementSource": source_entitlements,
                                "entitlementSourceSHA256": entitlement_sha256, "profile": profile})
                prefix = "" if relative == Path(".") else str(relative) + "/"
                mutable_files.update({prefix + executable, prefix + "embedded.mobileprovision"})
                signature_directories.append(prefix + "_CodeSignature/")

            output.parent.mkdir(parents=True, exist_ok=True)
            output.mkdir()
            output_created = True
            shutil.copytree(source, output, dirs_exist_ok=True)
            rows = []
            for target in targets:  # provider, keyboard, then containing app.
                bundle = output / target["relative"]
                profile = target["profile"]
                (bundle / "embedded.mobileprovision").write_bytes(profile["bytes"])
                run(["codesign", "--force", "--sign", certificate_sha1, "--timestamp=none", "--generate-entitlement-der",
                     "--entitlements", str(target["entitlementFile"]), str(bundle)], target["label"] + " development signing")
                run(["codesign", "--verify", "--strict", str(bundle)], target["label"] + " signed bundle verification")
                actual = signed_entitlements(bundle, target["label"])
                require(actual == target["desired"], "Signed permissions differ from the desired source entitlements")
                verify_entitlements(actual, profile["grants"], target["id"])
                require(certificate_der(bundle, temp, target["label"]) == profile["certificate"], "Signed leaf certificate differs from the approved profile certificate DER")
                actual_fingerprint, has_signature = macho_fingerprint(bundle / target["executable"])
                require(has_signature and actual_fingerprint == target["fingerprint"], "Mach-O sections, UUID or non-signing load commands changed")
                require(digest(bundle / "embedded.mobileprovision") == profile["sha256"] and digest(profile["path"]) == profile["sha256"],
                        "The embedded or approved input profile changed")
                require(digest(target["entitlementSource"]) == target["entitlementSourceSHA256"], "Source entitlement file changed during signing")
                rows.append({"bundleIdentifier": target["id"], "version": args.version, "build": args.build,
                             "sourceSignature": "verified" if target["sourceSigned"] else "absent-accepted",
                             "profileSHA256": profile["sha256"], "matchesApprovedProfileSHA256": True,
                             "profileExpiresUTC": profile["expiry"].isoformat(), "profileDeviceCount": 1,
                             "singlePhoneApprovalInherited": True, "freshDeviceQueryPerformed": False,
                             "explicitPPQFlagPresent": profile["explicitPPQFlagPresent"],
                             "profileCMSAppleSignatureVerified": True, "signatureVerified": True,
                             "signedEntitlementsMatchDesired": True, "signedEntitlementsAuthorizedByProfile": True,
                             "approvedCertificateDERMatchesSignature": True,
                             "machoSectionsAndUUIDUnchanged": True, "nonSignatureLoadCommandsUnchanged": True,
                             "machoFingerprintSHA256": json_fingerprint(actual_fingerprint),
                             "desiredSourceEntitlementsSHA256": target["entitlementSourceSHA256"]})
            run(["codesign", "--verify", "--strict", "--deep", str(output)], "Complete signed output verification")
            final_manifest = manifest(output)
            def mutable(name: str) -> bool:
                return name in mutable_files or any(name.startswith(prefix) for prefix in signature_directories)
            require({name: value for name, value in initial_manifest.items() if not mutable(name)} ==
                    {name: value for name, value in final_manifest.items() if not mutable(name)}, "A non-signing bundle file changed")
            require(manifest(source) == initial_manifest, "Compiled input app changed")
            require(digest(approval_path) == approval_sha256, "The original approval report changed")
            require(all(profile["expiry"] > datetime.now(timezone.utc) for profile in profile_map.values()), "An approved profile expired during signing")
            require(all(digest(output / "PlugIns/XiaotieKeyboard.appex/Pinyin" / name) == sha256 for name, sha256 in resource_hashes.items()),
                    "Dictionary or license resource fingerprint changed")
            report = {"createdAtUTC": datetime.now(timezone.utc).isoformat(), "team": TEAM,
                      "version": args.version, "build": args.build, "signingCertificateSHA1": certificate_sha1,
                      "approvedProfileReportSHA256": approval_sha256, "approvedProfileReportUnchanged": True,
                      "offlineProfileCount": 3, "onlyPreviouslyApprovedPhoneCovered": True,
                      "deviceMatchBasis": "Exact profile hashes pinned by the prior single-personal-iPhone approval report; no current connection query.",
                      "deviceIdentifiersRecorded": False, "freshDeviceQueryPerformed": False,
                      "explicitPPQFlagPresent": any(profile["explicitPPQFlagPresent"] for profile in profile_map.values()),
                      "inputAppUnchanged": True, "nonSigningFilesUnchanged": True,
                      "machoVerificationScope": "Thin arm64 header identity, UUID, all section metadata/bytes/relocations and non-signing load commands; excludes signature and LINKEDIT size bookkeeping; does not separately hash symbol/string-table bytes.",
                      "dictionaryAndLicenseSHA256": resource_hashes,
                      "compiledLocally": False, "privateKeyExported": False, "profilesDownloadedOrCreated": False,
                      "installed": False, "launched": False, "accountServiceRequests": False,
                      "outputApp": str(output), "bundles": rows}
        with report_path.open("x", encoding="utf-8") as stream:
            report_created = True
            json.dump(report, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
        print(json.dumps({"signed": True, "version": args.version, "build": args.build, "bundleCount": 3,
                          "freshDeviceQueryPerformed": False, "deviceIdentifiersRecorded": False,
                          "report": str(report_path)}, ensure_ascii=False))
        return 0
    except BaseException:
        if report_created and report_path.is_file() and not report_path.is_symlink():
            report_path.unlink()
        if output_created and output.is_dir() and not output.is_symlink():
            shutil.rmtree(output)
        raise


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except SafetyError as error:
        print("Compiled app signing stopped: " + str(error), file=sys.stderr)
        raise SystemExit(1)
    except KeyboardInterrupt:
        print("Compiled app signing interrupted; incomplete output was removed", file=sys.stderr)
        raise SystemExit(130)
    except Exception as error:
        print("Compiled app signing stopped: unexpected " + type(error).__name__ + "; no raw tool output recorded", file=sys.stderr)
        raise SystemExit(1)
