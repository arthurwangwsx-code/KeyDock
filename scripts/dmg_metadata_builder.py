"""仅处理调用方传入的自有构建目录；不修改原App，不操作其他卷。"""
import json,os,plistlib,re,struct,subprocess,uuid
from pathlib import Path
import release_delivery as delivery
from keydock_common import ROOT,tree_digest,PipelineError

def build(source,directory,app_name,expected_tree):
    source,directory=Path(source).absolute(),Path(directory).absolute()
    if Path(app_name).name!=app_name or not app_name.endswith('.app') or not re.fullmatch(r'[0-9a-f]{64}',expected_tree):
        raise PipelineError('Invalid recovery App name or expected digest')
    delivery.require_candidate(source,ROOT/'.local/pipeline')
    delivery.mkdir_durable(directory);delivery.require_candidate(directory,ROOT/'.local/pipeline')
    events=[]
    def command(name,args):
        r=subprocess.run([str(x) for x in args],capture_output=True,text=True,timeout=180)
        (directory/(name+'.log')).write_text((r.stdout or '')+'\n'+(r.stderr or ''))
        events.append({'name':name,'command':[str(x) for x in args],'exitCode':r.returncode})
        if r.returncode:raise PipelineError(name+' failed; retained '+str(directory))
        return r
    def image_info(image,mount=None,writable=True):
        data=plistlib.loads(subprocess.check_output(['/usr/bin/hdiutil','info','-plist']))
        matches=[x for x in data.get('images',[]) if x.get('image-path')==str(image)]
        if len(matches)!=1:raise PipelineError('Ambiguous recovery image')
        x=matches[0]
        if x.get('owner-uid')!=os.getuid() or x.get('writeable')!=writable:raise PipelineError('Recovery image owner/mode changed')
        mounted=[q for q in x['system-entities'] if q.get('mount-point')]
        if mount is None:
            if mounted:raise PipelineError('Filesystem checking requires unmounted own image')
        elif (len(mounted)!=1 or mounted[0]['mount-point']!=str(mount) or not mount.is_mount() or
              bool(os.statvfs(mount).f_flag & os.ST_RDONLY)==writable):
            raise PipelineError('Recovery mount identity changed')
        return x
    def detach(name,target):
        r=subprocess.run(['/usr/bin/hdiutil','detach',str(target)],capture_output=True,text=True,timeout=60)
        record={'exitCode':r.returncode,'stdout':r.stdout,'stderr':r.stderr}
        delivery.durable_json(directory/(name+'.json'),record)
        if r.returncode and not ('Simulators are still shutting down' in (r.stdout+r.stderr) or 'CoreDeviceService' in (r.stdout+r.stderr)):
            raise PipelineError('Unknown recovery cleanup failure')
        return record
    raw=directory/'hybrid.dmg';working=directory/'working.dmg';mount=directory/'working-volume';mount.mkdir(mode=0o700)
    command('makehybrid',['/usr/bin/hdiutil','makehybrid','-hfs','-hfs-volume-name','KeyDock','-o',raw,source])
    command('working',['/usr/bin/hdiutil','convert','-format','UDRW','-tasks','1','-o',working,raw])
    command('attach-working',['/usr/bin/hdiutil','attach','-nobrowse','-mountpoint',mount,'-plist',working]);image_info(working,mount,True)
    app=mount/app_name;original=source/app_name
    if tree_digest(app)!=expected_tree or tree_digest(original)!=expected_tree:raise PipelineError('Working App data/modes differ from frozen source')
    removed=[]
    for p in [app,*app.rglob('*')]:
        if p.is_symlink():continue
        names=command('attrs-working-'+str(len(events)),['/usr/bin/xattr',p]).stdout.splitlines()
        original_names=command('attrs-source-'+str(len(events)),['/usr/bin/xattr',original/p.relative_to(app)]).stdout.splitlines()
        for attr in ('com.apple.FinderInfo','com.apple.ResourceFork'):
            if attr in names and attr not in original_names:
                command('remove-'+str(len(removed)),['/usr/bin/xattr','-d',attr,p]);removed.append({'path':str(p.relative_to(mount)),'attribute':attr})
    command('verify-working',['/usr/bin/codesign','--verify','--deep','--strict',app])
    if tree_digest(app)!=expected_tree:raise PipelineError('Metadata normalization changed App bytes or modes')
    command('flush',['/bin/sync']);image_info(working,mount,True);working_cleanup=detach('working-cleanup',mount)
    snapshot=directory/'snapshot.dmg';copy=delivery.copy_payload(working,snapshot)
    with snapshot.open('rb') as f:
        header=f.read(512)
        if header[:2]!=b'ER':raise PipelineError('Expected Apple partition map')
        block=struct.unpack('>H',header[2:4])[0]
        if block not in (512,1024,2048,4096):raise PipelineError('Unknown recovery block size')
        f.seek(block);entry=f.read(block);count=struct.unpack('>I',entry[4:8])[0]
        if entry[:2]!=b'PM' or not 1<=count<=128:raise PipelineError('Invalid recovery partition map')
        parts=[]
        for n in range(1,count+1):
            f.seek(block*n);e=f.read(block)
            if e[:2]!=b'PM':raise PipelineError('Invalid partition record')
            if e[48:80].split(b'\0')[0]==b'Apple_HFS':parts.append((struct.unpack('>I',e[8:12])[0]*block,struct.unpack('>I',e[12:16])[0]*block))
        if len(parts)!=1:raise PipelineError('Recovery requires one HFS filesystem')
        offset,length=parts[0]
        if not 0<length<512*1024**2 or offset+length>snapshot.stat().st_size:raise PipelineError('Recovery filesystem exceeds its budget')
        fs=directory/'filesystem.hfs';f.seek(offset)
        with fs.open('xb') as out:
            remain=length
            while remain:
                data=f.read(min(remain,1024**2))
                if not data:raise PipelineError('Truncated recovery filesystem')
                out.write(data);remain-=len(data)
    with fs.open('rb') as input_file:
        input_file.seek(1024)
        if input_file.read(4)!=b'H+\x00\x04':raise PipelineError('Unknown raw filesystem')
    command('attach-fs',['/usr/bin/hdiutil','attach','-nomount','-imagekey','diskimage-class=CRawDiskImage','-plist',fs])
    x=image_info(fs)
    if x['blocksize']*x['blockcount']!=fs.stat().st_size or len(x['system-entities'])!=1:raise PipelineError('Raw device differs from owned file')
    dev=x['system-entities'][0]['dev-entry']
    if not re.fullmatch(r'/dev/disk\d+',dev):raise PipelineError('Unexpected recovery device')
    rawdev=dev.replace('/dev/disk','/dev/rdisk')
    delivery.durable_json(directory/'fs-device.json',{'image':str(fs),'device':dev,'owner':os.getuid(),'unmounted':True})
    if os.access(rawdev,os.R_OK|os.W_OK):
        command('fsck-repair',['/sbin/fsck_hfs','-fy',rawdev]);command('fsck-verify',['/sbin/fsck_hfs','-fn',rawdev])
    else:
        command('fsck-repair',['/usr/sbin/diskutil','repairVolume',dev]);command('fsck-verify',['/usr/sbin/diskutil','verifyVolume',dev])
    image_info(fs);fs_cleanup=detach('fs-cleanup',dev)
    clean=directory/'clean-filesystem.hfs';clean_copy=delivery.copy_payload(fs,clean);clean.chmod(0o400)
    final=directory/'final.dmg'
    command('compress-final',['/usr/bin/hdiutil','convert','-srcimagekey','diskimage-class=CRawDiskImage','-format','UDZO','-tasks','1','-o',final,clean]);command('verify-final',['/usr/bin/hdiutil','verify',final])
    if delivery.file_record(clean)!=clean_copy['copy']:raise PipelineError('Clean filesystem changed during compression')
    delivery.durable_json(directory/'builder.json',{'schemaVersion':1,'source':str(source),'appName':app_name,'expectedAppTree':expected_tree,'removedOnlyGeneratedAttributes':removed,'stableImageCopy':copy,'cleanFilesystemCopy':clean_copy,'workingCleanup':working_cleanup,'filesystemCleanup':fs_cleanup,'commands':events,'final':delivery.file_record(final)})
    return final
