#!/usr/bin/env python3
"""Author experimental handoffs to an already active Xiaotie keyboard.

Reuses the reviewed AppIntent/action-output serialization of the dynamic
clipboard shortcut. Does not read a user's Shortcuts library, sign, import,
execute, or claim that the iPhone keyboard transport works.
"""
import argparse
import copy
import hashlib
import json
from pathlib import Path
import plistlib
import sys

sys.dont_write_bytecode = True
import generate_shortcut as baseline
import generate_dynamic_shortcut as dynamic


ROOT = Path(__file__).resolve().parent
PREPARE = 'PrepareKeyboardInsertionIntent'
FILL = 'FillPreparedKeyboardTextIntent'


def intent(kind, identifier, **parameters):
    return dynamic.action(dynamic.BUNDLE_ID + '.' + kind, {
        'AppIntentDescriptor': {
            'AppIntentIdentifier': kind,
            'BundleIdentifier': dynamic.BUNDLE_ID,
            'Name': dynamic.APP_NAME,
            'TeamIdentifier': dynamic.TEAM_ID,
        },
        **parameters, 'UUID': identifier,
    })


def text_reference(identifier, name):
    return {
        'Value': {
            'string': '\ufffc',
            'attachmentsByRange': {
                '{0, 1}': baseline.output_reference(identifier, name)['Value'],
            },
        },
        'WFSerializationType': 'WFTextTokenString',
    }


def generate(with_list):
    tag = 'keyboard-list' if with_list else 'keyboard-fixed'
    key = lambda name: baseline.stable_id(tag + '-' + name)
    shortcut = copy.deepcopy(baseline.generate())
    shortcut['WFWorkflowName'] = '小贴记录直填' if with_list else '小贴键盘直填测试'
    prepare = intent(PREPARE, key('prepare'))
    fill = intent(FILL, key('fill'),
                  sessionToken=text_reference(key('prepare'), '键盘会话'),
                  text=text_reference(key('choose'), '所选小贴') if with_list else 'XT-BRIDGE-01')
    if not with_list:
        shortcut['WFWorkflowActions'] = [prepare, fill]
    else:
        shortcut['WFWorkflowActions'] = [
            prepare,
            intent(dynamic.INTENT_ID, key('recent'), limit=dynamic.LIMIT),
            dynamic.action('is.workflow.actions.conditional', {
                'WFInput': dynamic.conditional_input(key('recent'), '最近小贴'),
                'WFCondition': 100, 'WFControlFlowMode': 0, 'GroupingIdentifier': key('guard'),
            }),
            dynamic.action('is.workflow.actions.choosefromlist', {
                'WFInput': baseline.output_reference(key('recent'), '最近小贴'),
                'WFChooseFromListActionPrompt': '小贴 · 选一条直接输入',
                'WFChooseFromListActionSelectMultiple': False,
                'WFChooseFromListActionSelectAll': False, 'UUID': key('choose'),
            }),
            fill,
            dynamic.action('is.workflow.actions.conditional', {
                'WFControlFlowMode': 1, 'GroupingIdentifier': key('guard'),
            }),
            dynamic.action('is.workflow.actions.showresult', {
                'Text': {'Value': {'string': dynamic.EMPTY_MESSAGE, 'attachmentsByRange': {}},
                         'WFSerializationType': 'WFTextTokenString'},
            }),
            dynamic.action('is.workflow.actions.conditional', {
                'WFControlFlowMode': 2, 'GroupingIdentifier': key('guard'),
            }),
        ]
    return shortcut


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path, default=ROOT / 'unsigned-keyboard')
    args = parser.parse_args()
    args.output_dir.mkdir(parents=True, exist_ok=True)
    artifacts = []
    for with_list in [False, True]:
        shortcut = generate(with_list)
        name = shortcut['WFWorkflowName']
        raw = plistlib.dumps(shortcut, fmt=plistlib.FMT_BINARY, sort_keys=False)
        path = args.output_dir / (name + '.shortcut')
        path.write_bytes(raw)
        path.with_suffix('.review.plist').write_bytes(plistlib.dumps(shortcut, sort_keys=False))
        artifacts.append({'name': name, 'file': path.name, 'sha256': hashlib.sha256(raw).hexdigest(),
                          'actions': [a['WFWorkflowActionIdentifier'] for a in shortcut['WFWorkflowActions']]})
    sources = [Path(__file__), ROOT / 'generate_shortcut.py', ROOT / 'generate_dynamic_shortcut.py',
               ROOT.parent / 'MobileAutoFillDemo/App/KeyboardRelayIntents.swift']
    manifest = {'artifacts': artifacts, 'physicalDeviceValidated': False,
                'fixedVariantMustBeTestedFirst': True, 'changesClipboard': False,
                'automaticallySwitchesKeyboard': False, 'opensAppWhenRun': False,
                'sourceSHA256': {str(p.relative_to(ROOT.parent)): hashlib.sha256(p.read_bytes()).hexdigest()
                                 for p in sources}}
    (args.output_dir / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps(manifest, ensure_ascii=False))


if __name__ == '__main__':
    main()
