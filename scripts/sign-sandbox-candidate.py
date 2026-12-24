#!/usr/bin/env python3
"""Sign the complete remotely built local-only candidate. Does not build or launch."""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--app',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--identity',required=True)
args=parser.parse_args()
info=plistlib.loads((args.app/'Contents/Info.plist').read_bytes())
if info.get('CFBundleIdentifier')!='dev.clipdeck.sandboxcheck' or not info.get('XiaotieSandboxCandidate') or info.get('CloudKitContainerIdentifier'):
    parser.error('Only a cloud-free complete SandboxCandidate may be signed')
if args.output.exists(): parser.error('Use a fresh output path')
shutil.copytree(args.app,args.output)
requirement='=designated => anchor apple generic and identifier "dev.clipdeck.sandboxcheck" and certificate leaf[subject.OU] = "DWC76J37VD"'
entitlements=Path(__file__).resolve().parent.parent/'Configuration/SandboxCandidate.entitlements'
subprocess.run(['codesign','--force','--options','runtime','--sign',args.identity,'--requirements',requirement,'--entitlements',str(entitlements),str(args.output)],check=True)
subprocess.run(['codesign','--verify','--strict',str(args.output)],check=True)
print('Signed complete local-only sandbox candidate')
