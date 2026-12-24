#!/usr/bin/env python3
"""Author a dynamic mobile-library shortcut; never import, sign, or execute it."""
from pathlib import Path
import copy
import hashlib
import json
import plistlib
import sys


sys.dont_write_bytecode = True
import generate_shortcut as baseline


ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT / 'unsigned'
NAME = '小贴最近记录'
BUNDLE_ID = 'dev.xiaotie.autofilldemo'
INTENT_ID = 'GetRecentClipsIntent'
TEAM_ID = 'DWC76J37VD'
APP_NAME = '小贴输入法演示'
LIMIT = 30
EMPTY_MESSAGE = '暂无可用的小贴记录。请先在小贴输入法演示中同步或添加文字，再重新轻点背面。'
INTENT_SOURCE = ROOT.parent / 'MobileAutoFillDemo/App/MobileShortcuts.swift'
PROVENANCE_NAME = 'dynamic-serialization-provenance.md'
PUBLIC_EXPORT = {
    'shareURL': 'https://www.icloud.com/shortcuts/92af31e498984175abb536b38b2469c2',
    'contextURL': 'https://0xff.nu/ios-shortcuts/',
    'unsignedPlistSHA256': '23127c24f8b9d294fe2dd197437b5011c41078a0f38e6841c964185c6ab044f1',
    'verifiedFields': [
        'Custom AppIntent action identifier is BundleIdentifier.IntentTypeName',
        'AppIntentDescriptor has AppIntentIdentifier, BundleIdentifier, Name, TeamIdentifier',
        'Intent parameters are adjacent to AppIntentDescriptor and use Swift field names',
        'Conditional WFInput uses Type=Variable plus a nested WFTextTokenAttachment',
        'Conditional start/otherwise/end use one GroupingIdentifier and modes 0/1/2',
    ],
}


def action(identifier, parameters):
    return {'WFWorkflowActionIdentifier': identifier, 'WFWorkflowActionParameters': parameters}


def conditional_input(action_id, display_name):
    return {'Type': 'Variable', 'Variable': baseline.output_reference(action_id, display_name)}


def generate():
    # Reuse only root metadata and the ActionOutput helper. All fixed-fixture
    # actions are replaced; this artifact contains no copied clipboard history.
    shortcut = copy.deepcopy(baseline.generate())
    get_id = baseline.stable_id('dynamic-recent-clips')
    group_id = baseline.stable_id('dynamic-nonempty-guard')
    choose_id = baseline.stable_id('dynamic-selected-clip')
    copy_id = baseline.stable_id('dynamic-copy-selected-clip')
    end_id = baseline.stable_id('dynamic-guard-end')
    shortcut['WFWorkflowName'] = NAME
    shortcut['WFWorkflowActions'] = [
        action(BUNDLE_ID + '.' + INTENT_ID, {
            'AppIntentDescriptor': {
                'AppIntentIdentifier': INTENT_ID,
                'BundleIdentifier': BUNDLE_ID,
                'Name': APP_NAME,
                'TeamIdentifier': TEAM_ID,
            },
            # Set explicitly as well as having @Parameter(default: 30) in Swift.
            # Shortcuts must not need to ask for this non-optional parameter.
            'limit': LIMIT,
            'UUID': get_id,
        }),
        action('is.workflow.actions.conditional', {
            'WFInput': conditional_input(get_id, '最近小贴'),
            'WFCondition': 100,  # Has any value. No comparison literal required.
            'WFControlFlowMode': 0,
            'GroupingIdentifier': group_id,
        }),
        action('is.workflow.actions.choosefromlist', {
            'WFInput': baseline.output_reference(get_id, '最近小贴'),
            'WFChooseFromListActionPrompt': '小贴 · 最近记录',
            'WFChooseFromListActionSelectMultiple': False,
            'WFChooseFromListActionSelectAll': False,
            'UUID': choose_id,
        }),
        action('is.workflow.actions.setclipboard', {
            'WFInput': baseline.output_reference(choose_id, '所选小贴'),
            'WFLocalOnly': True,
            'UUID': copy_id,
        }),
        action('is.workflow.actions.conditional', {
            'WFControlFlowMode': 1,
            'GroupingIdentifier': group_id,
        }),
        action('is.workflow.actions.showresult', {
            'Text': {
                'Value': {'string': EMPTY_MESSAGE, 'attachmentsByRange': {}},
                'WFSerializationType': 'WFTextTokenString',
            },
        }),
        action('is.workflow.actions.conditional', {
            'WFControlFlowMode': 2,
            'GroupingIdentifier': group_id,
            'UUID': end_id,
        }),
    ]
    validate(shortcut)
    return shortcut


def validate(shortcut):
    """Validate authoring structure only; no Shortcuts or mobile code is run."""
    actions = shortcut['WFWorkflowActions']
    assert [a['WFWorkflowActionIdentifier'] for a in actions] == [
        BUNDLE_ID + '.' + INTENT_ID,
        'is.workflow.actions.conditional',
        'is.workflow.actions.choosefromlist',
        'is.workflow.actions.setclipboard',
        'is.workflow.actions.conditional',
        'is.workflow.actions.showresult',
        'is.workflow.actions.conditional',
    ]
    params = [a['WFWorkflowActionParameters'] for a in actions]
    descriptor = params[0]['AppIntentDescriptor']
    assert descriptor == {
        'AppIntentIdentifier': INTENT_ID, 'BundleIdentifier': BUNDLE_ID,
        'Name': APP_NAME, 'TeamIdentifier': TEAM_ID,
    }
    assert type(params[0]['limit']) is int and params[0]['limit'] == 30
    assert params[1]['WFInput'] == conditional_input(params[0]['UUID'], '最近小贴')
    assert params[1]['WFCondition'] == 100
    assert [params[i]['WFControlFlowMode'] for i in [1, 4, 6]] == [0, 1, 2]
    assert len({params[i]['GroupingIdentifier'] for i in [1, 4, 6]}) == 1
    assert params[2]['WFInput']['Value']['OutputUUID'] == params[0]['UUID']
    assert params[2]['WFChooseFromListActionSelectMultiple'] is False
    assert params[3]['WFInput']['Value']['OutputUUID'] == params[2]['UUID']
    assert params[3]['WFLocalOnly'] is True
    assert params[5]['Text']['Value']['string'] == EMPTY_MESSAGE
    # Copy occurs only inside the nonempty arm; the empty arm has no clipboard
    # action, and there are no actions after End If that could copy a fallback.
    assert [a['WFWorkflowActionIdentifier'] for a in actions[5:]] == [
        'is.workflow.actions.showresult', 'is.workflow.actions.conditional']
    assert shortcut['WFWorkflowInputContentItemClasses'] == []


def source_evidence():
    raw = INTENT_SOURCE.read_bytes()
    text = raw.decode('utf-8')
    required = [
        'struct GetRecentClipsIntent: AppIntent',
        'static let openAppWhenRun = false',
        '@Parameter(title: "最多条数", default: 30)',
        'var limit: Int',
        'ReturnsValue<[String]>',
    ]
    assert all(fragment in text for fragment in required), 'Companion intent signature changed; review before authoring'
    return {
        'path': str(INTENT_SOURCE.relative_to(ROOT.parent)),
        'sha256': hashlib.sha256(raw).hexdigest(),
        'intentType': INTENT_ID,
        'parameter': 'limit',
        'parameterType': 'Int',
        'parameterDefault': 30,
        'outputType': '[String]',
        'openAppWhenRun': False,
        'sourceReviewedOnly': True,
        'compiledMetadataVerified': False,
    }


def provenance_text():
    return '''# Dynamic shortcut serialization provenance

Static authoring on 2026-11-11. No reference or generated shortcut was imported,
signed, or executed by this generator. No personal shortcut library was read.

1. Apple built-in `ActionItems.wflow`:
   `/System/Library/PrivateFrameworks/WorkflowKit.framework/Versions/A/Resources/Gallery.bundle/Contents/Resources/ActionItems.wflow`
   SHA256 `ed525039f105c89a7a9e2705a9d51d18edb74ac766c5d376bf40357f77f0ad76`.
   Its Notes action uses the exact `AppIntentDescriptor` keys
   `AppIntentIdentifier`, `BundleIdentifier`, `Name`, and `TeamIdentifier`.
2. Public export: https://www.icloud.com/shortcuts/92af31e498984175abb536b38b2469c2
   Context: https://0xff.nu/ios-shortcuts/
   Unsigned plist SHA256 `23127c24f8b9d294fe2dd197437b5011c41078a0f38e6841c964185c6ab044f1`.
   A real Menu Box AppIntent is encoded as
   `<BundleIdentifier>.<IntentTypeName>` with the same descriptor keys. Its
   Swift `text` parameter is adjacent to the descriptor. Its native If uses
   `{ Type: Variable, Variable: <WFTextTokenAttachment> }` as `WFInput` and
   one `GroupingIdentifier` across control-flow modes 0, 1, and 2.
3. Operator meanings: https://tool.lu/index.php/fr_FR/skill/s/4df
   This published reference maps `WFCondition = 100` to Has Any Value and
   explains that existence conditions do not need a comparison literal.
   The dynamic artifact uses that condition to keep Choose and Copy entirely
   inside the nonempty arm. The empty arm displays a result and naturally ends.
4. Apple built-in `Haiku.wflow`, in the same Gallery directory:
   SHA256 `202c0063329d21afdc49297a97bd706f0d7eaedf74e460fa7f734cc4d3e630b2`.
   Its Show Result action uses `Text` as `WFTextTokenString` with `Value.string`
   and `attachmentsByRange`. The empty-state prompt reuses this field shape.
5. Local companion source: `MobileAutoFillDemo/App/MobileShortcuts.swift`.
   `GetRecentClipsIntent` declares `limit: Int` with a default of 30, returns
   `[String]`, and has `openAppWhenRun = false`. The generated action explicitly
   supplies the plist integer `limit = 30`; its runtime parameter resolution
   has not been verified. See the manifest for the reviewed source hash.

These checks establish field serialization and source agreement only. This
dynamic shortcut has not been signed, imported, or run on the user's iPhone.
The already-tested fixed-text variant A is a different artifact; its result
must not be generalized to this dynamic variant.

Required device checks: the intent is recognized without asking for limit;
records update between invocations; the list contains separate complete strings;
an empty library shows only the empty-state result and leaves the clipboard
unchanged; cancellation leaves the clipboard unchanged; choosing a record copies
only that record; Back Tap leaves each tested host and its input usable. The
companion AppIntent requires local device authentication; locked-device behavior
is not established. Automatic paste and automatic return are not implemented.

If import cannot resolve the custom intent, build the same workflow on iPhone:
add “小贴输入法演示 → 获取最近小贴” (最多条数 30), add If its result has any
value, place Choose from List and local-only Copy to Clipboard in that arm,
place Show Result (“暂无可用的小贴记录…”) in Otherwise, and end the If. Do not
replace the runtime result with the fixed demo list.
'''


def main():
    source = source_evidence()
    shortcut = generate()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    path = OUTPUT / (NAME + '.shortcut')
    raw = plistlib.dumps(shortcut, fmt=plistlib.FMT_BINARY, sort_keys=False)
    path.write_bytes(raw)
    (OUTPUT / (NAME + '.review.plist')).write_bytes(plistlib.dumps(shortcut, sort_keys=False))
    validate(plistlib.loads(raw))
    (OUTPUT / PROVENANCE_NAME).write_text(provenance_text(), encoding='utf-8')
    manifest = {
        'name': NAME,
        'variant': 'C-dynamic-mobile-library',
        'recordScope': 'Static authoring snapshot; physical-device validation is separate',
        'unsignedFile': path.name,
        'sha256': hashlib.sha256(raw).hexdigest(),
        'actionIdentifiers': [a['WFWorkflowActionIdentifier'] for a in shortcut['WFWorkflowActions']],
        'companionIntent': source,
        'explicitRecordLimit': LIMIT,
        'fixedFixtureCount': 0,
        'readsCurrentClipboard': False,
        'readsRecentMobileLibraryAtRuntime': True,
        'recordsReadDuringGeneration': False,
        'localClipboardOnly': True,
        'emptyRecordsBehavior': 'Native If Has Any Value guards Choose and Copy; empty arm shows a result and ends without clipboard actions',
        'cancelBehavior': 'Native Choose from List cancellation is expected to stop before Copy; not verified for this dynamic artifact',
        'opensAppsOrURLs': False,
        'networkActionsInShortcut': False,
        'fileActionsInShortcut': False,
        'scriptingActions': False,
        'persistsFetchedList': False,
        'logsRecordText': False,
        'automaticPaste': False,
        'automaticReturn': False,
        'shortcutSigned': False,
        'shortcutImported': False,
        'shortcutExecuted': False,
        'physicalDeviceValidation': 'pending-for-this-dynamic-artifact',
        'serializationReferences': [PUBLIC_EXPORT],
        'provenanceFile': PROVENANCE_NAME,
        'validationPerformed': ['Static action/branch/reference checks', 'Binary plist round-trip parsing', 'Companion Swift signature agreement'],
        'remainingValidation': [
            'Apple signing, import recognition, and companion compiled-intent metadata',
            'Explicit integer limit resolves without prompting',
            'Fresh dynamic records appear as separate full strings',
            'Zero records and cancellation leave the existing clipboard unchanged',
            'A selected record copies correctly, including multiline and emoji',
            'Back Tap host retention and input behavior per tested App',
        ],
    }
    (OUTPUT / (NAME + '.manifest.json')).write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'file': str(path), 'sha256': manifest['sha256'],
                      'actions': manifest['actionIdentifiers'], 'shortcutExecuted': False}, ensure_ascii=False))


if __name__ == '__main__':
    main()
