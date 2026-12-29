"""Local deployment regression tests. No network, GUI, accounts or phone."""
import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
TAG = 'v0.30.0-duo.84'
REPO = 'https://github.com/appleyancheng-art/Skydive-iOS-Duo'
KIT = 'Skydive-Duo-b84-Kit.zip'
FOLDER = 'Skydive-Duo-b84'
APP = 'payload/Skydive-Duo-b84-OriginalIcon-unsigned.ipa'
PIN = 'a9573817cc241a80adbe6a066bcc7815b60e0f6f4d704552e513c4c123e57104'
SKILL = 'skills/skydive-duo'
SCRIPT = SKILL + '/scripts/fetch-kit.sh'
SETUP = 'tools/setup.sh'

def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

class Release(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='Duo 部署 ')
        cls.addClassCleanup(cls.temp.cleanup)
        cls.base = Path(cls.temp.name)
        cls.assets = cls.base/'assets'
        cls.assets.mkdir()
        rows = [row.split('  ') for row in (ROOT/'SHA256SUMS').read_text().splitlines()]
        cls.files = {name: sha for sha, name in rows}
        if len(cls.files) != len(rows):
            raise ValueError('Repeated manifest entries')
        with zipfile.ZipFile(cls.assets/KIT,'w') as z:
            for name in [*cls.files,'SHA256SUMS']:
                z.write(ROOT/name, FOLDER+'/'+name)
        (cls.assets/'RELEASE-SHA256.txt').write_text(digest(cls.assets/KIT)+'  '+KIT+'\n')
        stub = cls.base/'curl'
        stub.write_text("""#!/bin/bash
set -eu
while [ "$1" != --output ]; do shift; done
file=$2
case "$file" in RELEASE-SHA256.txt|Skydive-Duo-b84-Kit.zip) ;; *) exit 20;; esac
test "$3" = "https://github.com/appleyancheng-art/Skydive-iOS-Duo/releases/download/v0.30.0-duo.84/$file" || exit 21
/bin/cp "$STUB/$file" "$file"
if [ "$CASE" = corrupt ] && [ "$file" = Skydive-Duo-b84-Kit.zip ]; then echo bad >> "$file"; fi
if [ "$CASE" = missing ] && [ "$file" = RELEASE-SHA256.txt ]; then echo invalid > "$file"; fi
if [ "$CASE" = duplicate ] && [ "$file" = RELEASE-SHA256.txt ]; then cat "$STUB/$file" >> "$file"; fi
""")
        stub.chmod(0o700)

    def stage(self,shell='/bin/bash',case='valid',inline=False):
        root=Path(tempfile.mkdtemp(dir=self.base,prefix='新电脑 '))
        cmd=[shell,str(ROOT/SCRIPT)]
        if inline:
            block=(ROOT/'AGENTS.md').read_text().split('```bash\n',1)[1].split('\n```',1)[0]
            cmd=[shell,'-c',block]
        env=dict(PATH=str(self.base)+':/usr/bin:/bin:/usr/sbin:/sbin',STUB=str(self.assets),CASE=case,
                 HOME=str(root),DEVELOPER_DIR='/no-xcode',LANG='en_US.UTF-8')
        proc=subprocess.run(cmd,env=env,cwd=root,capture_output=True,text=True,timeout=40)
        unpacked=list(root.glob('Skydive-84.*/'+FOLDER))
        if case=='valid':
            self.assertEqual(proc.returncode,0,proc.stderr)
            self.assertEqual(len(unpacked),1)
            kit=unpacked[0]
            self.assertIn('构建 84',proc.stdout)
            self.assertIn(str(kit),proc.stdout)
            self.assertEqual(digest(kit/APP),PIN)
            self.assertFalse((kit/'downloads').exists())
            self.assertTrue((kit/'tools/check-skydive-device.py').is_file())
            return kit
        self.assertNotEqual(proc.returncode,0)
        self.assertEqual(unpacked,[])

    def test_mac_entry_on_clean_path(self):
        self.stage()
        self.stage(inline=True)
        if Path('/bin/zsh').exists():
            self.stage('/bin/zsh',inline=True)

    def test_reject_bad_archives(self):
        for error in ('corrupt','missing','duplicate'):
            with self.subTest(error=error):
                self.stage(case=error)

    def test_wrong_or_multiple_ipas_and_corruption(self):
        kit=self.stage()
        def reject():
            proc=subprocess.run(['bash',SETUP,'check'], cwd=kit,capture_output=True,timeout=30)
            self.assertNotEqual(proc.returncode,0)
        for name in ['Skydive-Duo-b83-OriginalIcon-unsigned.ipa','Skydive-Duo-b84-NetworkExtension-unsigned.ipa']:
            extra=kit/'payload'/name
            extra.write_bytes(b'not this build')
            reject()
            extra.unlink()
        with (kit/APP).open('ab') as f:
            f.write(b'changed')
        reject()

    def test_reject_mixed_configuration(self):
        kit=self.stage()
        (kit/'config/Skydive-Loopback.yaml').write_text('tun: {}\n')
        proc=subprocess.run(['bash',SETUP,'check'],cwd=kit,capture_output=True)
        self.assertNotEqual(proc.returncode,0)

    def test_deployment_consistency(self):
        for n in [APP,SETUP,SCRIPT,SKILL+'/SKILL.md','AGENTS.md','docs/windows.md','tests/test_deployment.py','App/DUO-84.md']:
            self.assertEqual(self.files[n],digest(ROOT/n))
        for n in ['AGENTS.md','README.md','docs/install.md','docs/windows.md',SCRIPT]:
            self.assertIn(REPO+'/releases/download/'+TAG,(ROOT/n).read_text())
        self.assertIn(digest(ROOT/SETUP),(ROOT/SCRIPT).read_text())
        self.assertIn(digest(ROOT/'tools/check.ps1'),(ROOT/'docs/windows.md').read_text())
        self.assertIn(PIN,(ROOT/'tools/check.ps1').read_text())
        self.assertEqual(digest(ROOT/APP),PIN)
        self.assertEqual([x.name for x in (ROOT/'payload').glob('*.ipa')],[Path(APP).name])

    def test_real_ipa_and_prompt_labels(self):
        base='Payload/CellUseDemo.app/'
        with zipfile.ZipFile(ROOT/APP) as z:
            self.assertIsNone(z.testzip())
            self.assertEqual([n for n in z.namelist() if n.endswith('.appex/Info.plist')],
                             [base+'PlugIns/SkydiveActivity.appex/Info.plist'])
            for sub in ('','PlugIns/SkydiveActivity.appex/'):
                info=plistlib.loads(z.read(base+sub+'Info.plist'))
                self.assertEqual((info['CFBundleVersion'],info['MinimumOSVersion']),('84','27.0'))
                self.assertEqual(info['CFBundleIdentifier'],'com.raynan.celluse'+('.activity' if sub else ''))
            strings=plistlib.loads(z.read(base+'zh-Hans.lproj/Localizable.strings'))
            helptext=(ROOT/'AGENTS.md').read_text()
            for key in ['Checking your iPhone','Let’s try again','Screen connected','Touch controls ready']:
                self.assertIn(strings[key],helptext)
            binary=z.read(base+'CellUseDemo.debug.dylib')
            for item in ('skydive84','你好，Duo 84 👍','[[skydive:send-button X Y]]'):
                self.assertIn(item.encode(),binary)
            self.assertNotIn('允许使用内置 VPN'.encode(),binary)

if __name__ == '__main__':
    unittest.main()
