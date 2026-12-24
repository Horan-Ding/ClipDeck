#!/usr/bin/env python3
"""Locally sign a remotely-built, cloud-free sandbox experiment. Never builds or runs."""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--app', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--identity', required=True)
parser.add_argument('--sandbox', action='store_true')
args = parser.parse_args()
if args.output.exists():
    parser.error('Use a fresh output path')
info = plistlib.loads((args.app/'Contents/Info.plist').read_bytes())
if info['CFBundleIdentifier'] not in ('dev.clipdeck.sandboxcheck', 'dev.clipdeck.sandboxreceiver'):
    parser.error('Only the isolated sandbox experiment can be signed by this script')
shutil.copytree(args.app, args.output)
requirement = '=designated => anchor apple generic and identifier "' + info['CFBundleIdentifier'] + '" and certificate leaf[subject.OU] = "DWC76J37VD"'
command = ['codesign','--force','--options','runtime','--sign',args.identity,'--requirements',requirement]
if args.sandbox:
    command += ['--entitlements',str(Path(__file__).resolve().parent.parent/'Configuration/SandboxFeasibility.entitlements')]
command.append(str(args.output))
subprocess.run(command, check=True)
subprocess.run(['codesign','--verify','--strict',str(args.output)], check=True)
print('Signed isolated', 'sandbox' if args.sandbox else 'control', info['CFBundleIdentifier'])
