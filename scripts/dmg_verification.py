"""发行资产的只读核验与独立清理回执；安装仍使用严格卸载流程。"""
from datetime import datetime, timezone
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import uuid

import release_delivery as delivery
from keydock_common import PipelineError


def owned_mount(image, mount, run_command):
    """只认领准确缓存文件、当前UID和准确挂载点，拒绝可写卷或身份不明的卷。"""
    data = run_command(["/usr/bin/hdiutil", "info", "-plist"], capture=True)
    images = [value for value in plistlib.loads(data.encode()).get("images", [])
              if value.get("image-path") == str(image)]
    if not images:
        if mount.is_mount(): raise PipelineError("Verification mount belongs to another image")
        return False
    if len(images) != 1: raise PipelineError("Ambiguous verification image")
    image_info = images[0]
    entities = [value for value in image_info.get("system-entities", []) if value.get("mount-point")]
    if (image_info.get("owner-uid") != os.getuid() or image_info.get("writeable") is not False or
            len(entities) != 1 or entities[0]["mount-point"] != str(mount) or
            not re.fullmatch(r"/dev/disk\d+(?:s\d+)*", entities[0].get("dev-entry", "")) or
            mount.is_symlink() or not mount.is_mount() or
            not os.statvfs(mount).f_flag & os.ST_RDONLY):
        raise PipelineError("Verification image is not the owned read-only mount")
    return True


def known_system_dissent(result):
    reason = "\n".join(value.strip() for value in (result.stdout, result.stderr) if value and value.strip())[:2048]
    known = (result.returncode != 0 and
             ("Simulators are still shutting down" in reason or "CoreDeviceService" in reason))
    return known, reason


def verify(image, expected_app, cache_root, receipt_root, inspect_app, compare_app, run_command):
    """每次重验内容与Gatekeeper；只对验证成功后的已知OS拒绝延后清理。"""
    image = Path(image).absolute()
    source = delivery.file_record(image)
    cache_root = Path(cache_root).absolute()
    directory = cache_root / source["sha256"]
    delivery.mkdir_durable(directory)
    delivery.require_candidate(directory, cache_root)
    with delivery.exclusive(directory / "operator.lock"):
        return _verify(image, source, expected_app, directory, receipt_root, inspect_app, compare_app, run_command)


def _verify(image, source, expected_app, directory, receipt_root, inspect_app, compare_app, run_command):
    cached = directory / "input.dmg"
    input_receipt = directory / "input.json"
    if not cached.exists() and not cached.is_symlink():
        if input_receipt.exists(): raise PipelineError("Verification input disappeared; preserve its receipt")
        delivery.copy_payload(image, cached)
        os.chmod(cached, 0o400)
    cached_facts = delivery.file_record(cached)
    if (cached_facts["sha256"], cached_facts["bytes"]) != (source["sha256"], source["bytes"]):
        raise PipelineError("Verification copy differs from the exact release image")
    if input_receipt.exists():
        if delivery.read_receipt(input_receipt) != {"schemaVersion": 1, "input": cached_facts}:
            raise PipelineError("Verification input identity changed")
    else: delivery.durable_json(input_receipt, {"schemaVersion": 1, "input": cached_facts})
    mount = directory / "volume"
    if mount.is_symlink(): raise PipelineError("Verification mount cannot be a symbolic link")
    mount.mkdir(mode=0o700, exist_ok=True)
    receipt_path = Path(receipt_root) / (str(uuid.uuid4()) + ".json")
    receipt = {"schemaVersion": 1, "image": cached_facts, "sourceImage": source,
               "mount": str(mount), "sourceCommit": expected_app.get("commit"),
               "bundleSHA256": expected_app.get("bundle_sha256"),
               "verification": "NOT_VERIFIED", "cleanup": {"state": "not-started"},
               "createdAt": datetime.now(timezone.utc).isoformat()}
    verification_error = None
    claimed = False
    try:
        if not owned_mount(cached, mount, run_command):
            # 独占新目录必须为空；不覆盖或认领路径里已有的普通文件。
            facts = mount.lstat()
            if (not stat.S_ISDIR(facts.st_mode) or facts.st_uid != os.getuid() or
                    stat.S_IMODE(facts.st_mode) & 0o077 or any(mount.iterdir())):
                raise PipelineError("Verification mount directory is not empty and private")
            run_command(["/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse",
                         "-mountpoint", mount, "-plist", cached], capture=True)
        claimed = owned_mount(cached, mount, run_command)
        if not claimed: raise PipelineError("Verification image did not mount")
        actual = inspect_app(mount / "KeyDock.app")
        compare_app(actual, expected_app)
        run_command(["/usr/sbin/spctl", "--assess", "--type", "execute", mount / "KeyDock.app"], capture=True)
        if not owned_mount(cached, mount, run_command): raise PipelineError("Verification mount disappeared")
        if delivery.file_record(image) != source or delivery.file_record(cached) != cached_facts:
            raise PipelineError("Verification image changed during validation")
        receipt["verification"] = "PASS"
        delivery.durable_json(receipt_path, receipt)
    except Exception as error:
        verification_error = error
        receipt["verification"] = "FAIL"
        receipt["verificationError"] = str(error)[:2048]
    cleanup_error = None
    try:
        # 即使先前验证失败，也只能对刚刚重新确认身份的自有卷尝试普通卸载。
        if owned_mount(cached, mount, run_command):
            result = subprocess.run(["/usr/bin/hdiutil", "detach", mount], capture_output=True, text=True, timeout=60)
            known, reason = known_system_dissent(result)
            remains = owned_mount(cached, mount, run_command)
            if result.returncode or remains:
                receipt["cleanup"] = {"state": "pending-os-dissent" if known and remains else "failed",
                                      "exitCode": result.returncode, "reason": reason}
                if not known or not remains:
                    cleanup_error = PipelineError("Verification volume cleanup failed: " + reason)
            else: receipt["cleanup"] = {"state": "complete"}
        else: receipt["cleanup"] = {"state": "complete"}
    except Exception as error:
        cleanup_error = error
        receipt["cleanup"] = {"state": "failed", "reason": str(error)[:2048]}
    try:
        if delivery.file_record(image) != source or delivery.file_record(cached) != cached_facts:
            raise PipelineError("Verification image changed before completion")
    except Exception as error:
        verification_error = verification_error or error
        receipt["verification"] = "FAIL"
        receipt["verificationError"] = str(verification_error)[:2048]
    delivery.durable_json(receipt_path, receipt)
    delivery.durable_json(directory / "latest.json", receipt)
    if verification_error is not None:
        reason = "DMG verification failed: " + str(verification_error)
        if receipt["cleanup"]["state"] != "complete": reason += "; cleanup: " + str(receipt["cleanup"])
        raise PipelineError(reason + "; receipt: " + str(receipt_path)) from verification_error
    if cleanup_error is not None:
        raise PipelineError(str(cleanup_error) + "; receipt: " + str(receipt_path)) from cleanup_error
    if receipt["verification"] != "PASS" or not claimed:
        raise PipelineError("DMG has no successful owned content verification")
    if receipt["cleanup"]["state"] != "complete":
        print("Verified DMG; owned read-only cleanup pending: " + str(receipt_path), flush=True)
    return receipt
