"""恢复未提交的DMG creator；只处理当前干净源码的原有合格候选。"""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import uuid

import dmg_metadata_builder
import keydock
import release_delivery as delivery
from keydock_common import PipelineError,source_identity,sha256

def gate_command(arguments,tool=None):
    configured=os.environ.get("PERSONAL_BUILD_STORAGE_TOOL")
    path=Path(tool or configured or Path.home()/"project/_workspace/tools/build_storage.py")
    if not path.is_file():
        if tool is not None or configured or path.parent.parent.is_dir():
            raise PipelineError("Shared build storage tool unavailable")
        return None
    program="import sys;sys.path.insert(0,"+repr(str(keydock.ROOT/"scripts"))+");from recover_dmg_creator import main;main()"
    return [sys.executable,str(path),"run","--source-root",str(keydock.ROOT),"--expected-gib","4","--access","write",
            "--task-name","keydock-recover-dmg-creator","--cpu-slots","2","--memory-gib","4","--",
            sys.executable,"-c",program,*arguments]

def load_context(override=None):
    identity=source_identity()
    registry=delivery.read_receipt(keydock.ROOT/".local/release-delivery/candidates"/(keydock.CONFIG["version"]+".json"))
    if registry.get("schemaVersion")!=1 or registry.get("source")!=identity:
        raise PipelineError("Candidate registry differs from current clean source")
    work=Path(registry["work"]).absolute()
    if override is not None and Path(override).absolute()!=work:
        raise PipelineError("Recovery path differs from registered candidate")
    delivery.require_candidate(work,keydock.ROOT/".local/pipeline")
    candidate=delivery.read_receipt(work/"candidate.json")
    expected={"source":identity,"version":keydock.CONFIG["version"],"buildNumber":keydock.CONFIG["buildNumber"],"teamID":keydock.CONFIG["teamID"]}
    if candidate.get("schemaVersion")!=1 or any(candidate.get(k)!=v for k,v in expected.items()):
        raise PipelineError("Candidate identity or schema is incompatible")
    if os.path.lexists(work/"inputs/notary-dmg.json"):
        raise PipelineError("DMG has a submission record; preserve its input and use normal package recovery")
    if os.path.lexists(work/"creator-file.json"):
        raise PipelineError("Creator is checkpointed; use normal package recovery")
    qualification=keydock.quality.require_local(identity)
    if candidate.get("qualificationSHA256")!=keydock.quality.digest(qualification):
        raise PipelineError("Candidate qualification changed")
    keydock.quality.core_ci(identity,candidate["coreCI"]["id"])
    image_root=work/"image";delivery.require_candidate(image_root,keydock.ROOT/".local/pipeline")
    if ({p.name for p in image_root.iterdir()}!={"KeyDock.app","Applications","INSTALL.txt"} or
        not (image_root/"Applications").is_symlink() or os.readlink(image_root/"Applications")!="/Applications" or
        (image_root/"INSTALL.txt").is_symlink() or (image_root/"KeyDock.app").is_symlink() or
        (work/"app/KeyDock.app").is_symlink()):
        raise PipelineError("Recovery image contents are not the frozen package layout")
    app=keydock.inspect_app(work/"app/KeyDock.app")
    keydock.compare_unstapled_app(app,candidate["appFacts"])
    keydock.compare_app_payloads(keydock.inspect_app(image_root/"KeyDock.app"),app)
    confirmed={"schemaVersion":1,"appBundleSHA256":app["bundle_sha256"],"installSHA256":sha256(keydock.ROOT/"release/INSTALL.txt")}
    if delivery.read_receipt(work/"image-complete.json")!=confirmed or sha256(image_root/"INSTALL.txt")!=confirmed["installSHA256"]:
        raise PipelineError("Frozen image completion record changed")
    return identity,work,image_root,app,confirmed

def recover(override=None):
    identity,work,image_root,expected,confirmed=load_context(override)
    creator=work/"creator/generated.dmg"
    directory=work/"creator"/("metadata-normalized-"+str(uuid.uuid4()))
    def produce():
        final=dmg_metadata_builder.build(image_root,directory,"KeyDock.app",expected["bundle_sha256"])
        delivery.copy_payload(final,creator)
        original=keydock.inspect_app
        def inspect_checked(app):
            mount=Path(app).parent;names={p.name for p in mount.iterdir()}
            allowed={"KeyDock.app","Applications","INSTALL.txt",".fseventsd",".Trashes",".Spotlight-V100",
                     ".HFS+ Private Directory Data\r","Desktop DB","Desktop DF"}
            if not {"KeyDock.app","Applications","INSTALL.txt"}.issubset(names) or not names.issubset(allowed):
                raise PipelineError("Unexpected recovery volume contents")
            if not (mount/"Applications").is_symlink() or os.readlink(mount/"Applications")!="/Applications":
                raise PipelineError("Recovery Applications link changed")
            if sha256(mount/"INSTALL.txt")!=confirmed["installSHA256"]:
                raise PipelineError("Recovery installation text changed")
            return original(app)
        keydock.inspect_app=inspect_checked
        try:keydock.verify_dmg_contents(creator,expected,defer_cleanup=True)
        finally:keydock.inspect_app=original
    delivery.FrozenFiles(work).file("creator",creator,produce,rebuild=True)
    if source_identity()!=identity:raise PipelineError("Source changed during creator recovery")
    keydock.compare_app_payloads(keydock.inspect_app(image_root/"KeyDock.app"),expected)
    receipt={"schemaVersion":1,"source":identity,"factoryEvidence":str(directory),"appBundleSHA256":expected["bundle_sha256"],
             "creator":delivery.file_record(creator),"fullContentVerified":True,"sourceAppUnchanged":True}
    delivery.durable_json(work/"metadata-creator-recovery.json",receipt)
    print("Creator recovered; resume normal package/ship. Receipt: "+str(work/"metadata-creator-recovery.json"))
    return receipt

def main(arguments=None):
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--resume-work",type=Path)
    args=parser.parse_args(arguments)
    recover(args.resume_work)

if __name__=="__main__":
    try:
        command=gate_command(sys.argv[1:]) if not any(x in sys.argv[1:] for x in ("-h","--help")) else None
        if command is not None:raise SystemExit(subprocess.call(command,cwd=keydock.ROOT))
        main()
    except (PipelineError,OSError) as error:
        print("FAIL: "+str(error),file=sys.stderr);raise SystemExit(1)
