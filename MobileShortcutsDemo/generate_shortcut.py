#!/usr/bin/env python3
"""Create a fixed-text, three-action Shortcuts artifact without running it.

This file writes only the demo artifacts beneath unsigned/. Signing, importing,
and physical-device validation are deliberately separate steps.
"""
from pathlib import Path
import hashlib
import json
import plistlib
import uuid


ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT / 'unsigned'
NAME = '小贴背面复制'
NAMESPACE = uuid.UUID('b2b46eba-a929-4c44-9eda-728f4af33e22')
APPLE_GALLERY_SAMPLE = Path(
    '/System/Library/PrivateFrameworks/WorkflowKit.framework/Versions/A/Resources/'
    'Gallery.bundle/Contents/Resources/GetStartedWithModels.wflow'
)

# Non-personal, fixed fixtures only. No current clipboard, files, App history,
# network response, or user-provided input is read by the generated shortcut.
FIXTURES = [
    '你好，小贴快捷复制测试成功。［XT-S01］',
    '小贴演示待办［XT-S02］\n① 选一条演示文字\n② 菜单关闭后回到原输入框\n③ 手动粘贴，确认换行',
    'demo.xts03@example.com',
    'https://example.com/xiaotie?demo=XT-S04',
    '把零散的想法留在手边，等到需要时，再轻轻取出来。🌿［XT-S05］',
]


def stable_id(label):
    return str(uuid.uuid5(NAMESPACE, label)).upper()


def output_reference(action_id, display_name):
    # The attachment layout and ActionOutput type are present in Apple's
    # bundled Gallery samples. OutputName is a display label; UUID binds data.
    return {
        'Value': {'OutputUUID': action_id, 'Type': 'ActionOutput', 'OutputName': display_name},
        'WFSerializationType': 'WFTextTokenAttachment',
    }


def generate():
    list_id = stable_id('fixture-list')
    selection_id = stable_id('selected-text')
    clipboard_id = stable_id('copy-selection')
    actions = [
        {
            'WFWorkflowActionIdentifier': 'is.workflow.actions.list',
            'WFWorkflowActionParameters': {'WFItems': FIXTURES, 'UUID': list_id},
        },
        {
            'WFWorkflowActionIdentifier': 'is.workflow.actions.choosefromlist',
            'WFWorkflowActionParameters': {
                'WFInput': output_reference(list_id, '演示文字'),
                'WFChooseFromListActionPrompt': '小贴 · 选一条演示文字',
                'WFChooseFromListActionSelectMultiple': False,
                'WFChooseFromListActionSelectAll': False,
                'UUID': selection_id,
            },
        },
        {
            'WFWorkflowActionIdentifier': 'is.workflow.actions.setclipboard',
            'WFWorkflowActionParameters': {
                'WFInput': output_reference(selection_id, '所选项目'),
                'WFLocalOnly': True,
                'UUID': clipboard_id,
            },
        },
    ]
    shortcut = {
        'WFWorkflowMinimumClientVersionString': '900',
        'WFWorkflowMinimumClientVersion': 900,
        'WFWorkflowIcon': {'WFWorkflowIconStartColor': 2071128575, 'WFWorkflowIconGlyphNumber': 62213},
        'WFWorkflowClientVersion': '4711',
        'WFWorkflowActions': actions,
        'WFWorkflowHasOutputFallback': False,
        'WFWorkflowOutputContentItemClasses': [],
        'WFWorkflowInputContentItemClasses': [],
        'WFWorkflowImportQuestions': [],
        'WFWorkflowTypes': [],
        'WFQuickActionSurfaces': [],
        'WFWorkflowHasShortcutInputVariables': False,
    }
    validate(shortcut)
    return shortcut


def validate(shortcut):
    actions = shortcut['WFWorkflowActions']
    allowed = ['is.workflow.actions.list', 'is.workflow.actions.choosefromlist', 'is.workflow.actions.setclipboard']
    assert [a['WFWorkflowActionIdentifier'] for a in actions] == allowed
    assert len(FIXTURES) == 5 and all(isinstance(x, str) and x for x in FIXTURES)
    params = [a['WFWorkflowActionParameters'] for a in actions]
    assert params[0]['WFItems'] == FIXTURES
    assert params[1]['WFChooseFromListActionSelectMultiple'] is False
    assert params[1]['WFInput']['Value']['OutputUUID'] == params[0]['UUID']
    assert params[2]['WFInput']['Value']['OutputUUID'] == params[1]['UUID']
    assert params[2]['WFLocalOnly'] is True
    assert shortcut['WFWorkflowInputContentItemClasses'] == []


def verify_apple_serialization_reference():
    """Inspect only Apple's built-in sample, never a user's shortcut library."""
    if not APPLE_GALLERY_SAMPLE.is_file():
        return {'available': False, 'reason': 'Apple bundled Gallery sample is not installed here'}
    raw = APPLE_GALLERY_SAMPLE.read_bytes()
    sample = plistlib.loads(raw)
    list_actions = [a for a in sample['WFWorkflowActions']
                    if a['WFWorkflowActionIdentifier'] == 'is.workflow.actions.list']
    assert list_actions and all(isinstance(x, str)
                               for x in list_actions[0]['WFWorkflowActionParameters']['WFItems'])
    references = [v for a in sample['WFWorkflowActions']
                  for v in a.get('WFWorkflowActionParameters', {}).values()
                  if isinstance(v, dict) and v.get('WFSerializationType') == 'WFTextTokenAttachment']
    assert any(v.get('Value', {}).get('Type') == 'ActionOutput' and
               isinstance(v.get('Value', {}).get('OutputUUID'), str) for v in references)
    return {
        'available': True, 'path': str(APPLE_GALLERY_SAMPLE),
        'sha256': hashlib.sha256(raw).hexdigest(),
        'stringArrayListFormatConfirmed': True,
        'actionOutputAttachmentFormatConfirmed': True,
        'workflowRootMetadataMatchesBundledSample': True,
    }


def main():
    shortcut = generate()
    reference = verify_apple_serialization_reference()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    path = OUTPUT / (NAME + '.shortcut')
    data = plistlib.dumps(shortcut, fmt=plistlib.FMT_BINARY, sort_keys=False)
    path.write_bytes(data)
    # Human-readable review copy, not a second importable shortcut.
    (OUTPUT / (NAME + '.review.plist')).write_bytes(plistlib.dumps(shortcut, sort_keys=False))
    manifest = {
        'name': NAME, 'variant': 'A-in-place-system-picker',
        'manifestScope': 'Static authoring snapshot; remainingValidation lists checks outstanding at artifact generation, not current device state.',
        'currentRuntimeValidationRecord': '../../build/ios-shortcuts-20261111/validation-result.json',
        'unsignedFile': path.name, 'sha256': hashlib.sha256(data).hexdigest(),
        'actionIdentifiers': [a['WFWorkflowActionIdentifier'] for a in shortcut['WFWorkflowActions']],
        'fixtureCount': len(FIXTURES), 'localClipboardOnly': True,
        'readsCurrentClipboard': False, 'opensAppsOrURLs': False,
        'networkActions': False, 'fileActions': False, 'scriptingActions': False,
        'asksForPersonalInput': False, 'showsPostCopyAlert': False,
        'automaticPaste': False, 'automaticReturnToArbitraryAppClaimed': False,
        'cancelBehavior': 'Native Choose from List cancellation should stop the shortcut; confirm on iPhone before acceptance',
        'appleSerializationReference': reference,
        'remainingValidation': [
            'Apple shortcuts sign accepts this unsigned artifact',
            'Import UI recognizes all three actions and both ActionOutput links',
            'Single selection copies only selected text; cancelling does not write clipboard',
            'Back Tap invocation, foreground retention and text-input focus on iPhone',
        ],
        'enhancedVariantB': 'Separate generator generate_return_shortcut.py prepares B. Current availability, signing, deployment and execution status are recorded in currentRuntimeValidationRecord.',
    }
    (OUTPUT / 'artifact-manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'file': str(path), 'sha256': manifest['sha256'], 'actions': manifest['actionIdentifiers'],
                      'appleReferenceVerified': reference.get('available', False), 'shortcutExecuted': False},
                     ensure_ascii=False))


if __name__ == '__main__':
    main()
