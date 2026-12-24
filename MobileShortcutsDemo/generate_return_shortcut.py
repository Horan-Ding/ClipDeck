#!/usr/bin/env python3
"""Author fallback B without importing, signing, or running any shortcut.

The current App is an ActionOutput magic variable valid only during this run.
It is not written to clipboard, files, preferences, or an external service.
"""
from pathlib import Path
import copy
import hashlib
import json
import plistlib
import sys


# Reuse the exact baseline fixtures and Apple-sample serialization helper while
# avoiding even a Python cache write beside the baseline generator.
sys.dont_write_bytecode = True
import generate_shortcut as baseline


ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT / 'unsigned'
NAME = '小贴背面复制并返回'
PROVENANCE_FILE = 'return-serialization-provenance.md'
REFERENCE_EXPORTS = [
    {
        'shareURL': 'https://www.icloud.com/shortcuts/c849b4e9c27e492787a661a30de6b028',
        'contextURL': 'https://www.reddit.com/r/shortcuts/comments/1iq5k90/',
        'unsignedPlistSHA256': '1ceab5b013b7ba8b3b704d0f7f02bed9c86215b1b6da70bf6b327a976eb40bba',
        'verifiedFields': [
            'getcurrentapp action identifier and UUID output',
            'openapp WFSelectedApp accepts an ActionOutput WFTextTokenAttachment',
            'WFSelectedApp OutputUUID references the getcurrentapp UUID',
        ],
    },
    {
        'shareURL': 'https://www.icloud.com/shortcuts/7f69660bbdca41e19673df140ad335fe',
        'contextURL': 'https://www.reddit.com/r/shortcuts/comments/1hp6y15/',
        'unsignedPlistSHA256': '78a51a89b22c4db746f931c37fa25d4577d8b50022233463e36cbe5e65854b89',
        'verifiedFields': [
            'getcurrentapp supports WFVisibleAppScope = Current',
            'getcurrentapp output is identified by its UUID',
        ],
    },
]


def generate():
    shortcut = copy.deepcopy(baseline.generate())
    original_app_id = baseline.stable_id('return-variant-original-app')
    reopen_id = baseline.stable_id('return-variant-reopen-original-app')
    shortcut['WFWorkflowName'] = NAME
    shortcut['WFWorkflowActions'] = [
        {
            'WFWorkflowActionIdentifier': 'is.workflow.actions.getcurrentapp',
            'WFWorkflowActionParameters': {
                'WFVisibleAppScope': 'Current',
                'UUID': original_app_id,
            },
        },
        *shortcut['WFWorkflowActions'],
        {
            'WFWorkflowActionIdentifier': 'is.workflow.actions.openapp',
            'WFWorkflowActionParameters': {
                'WFSelectedApp': baseline.output_reference(original_app_id, 'Current App'),
                'UUID': reopen_id,
            },
        },
    ]
    validate(shortcut)
    return shortcut


def validate(shortcut):
    """Check authoring invariants only; this does not run Shortcuts actions."""
    actions = shortcut['WFWorkflowActions']
    assert [a['WFWorkflowActionIdentifier'] for a in actions] == [
        'is.workflow.actions.getcurrentapp',
        'is.workflow.actions.list',
        'is.workflow.actions.choosefromlist',
        'is.workflow.actions.setclipboard',
        'is.workflow.actions.openapp',
    ]
    params = [a['WFWorkflowActionParameters'] for a in actions]
    assert params[0]['WFVisibleAppScope'] == 'Current'
    assert params[1]['WFItems'] == baseline.FIXTURES
    assert params[2]['WFChooseFromListActionSelectMultiple'] is False
    assert params[2]['WFInput']['Value']['OutputUUID'] == params[1]['UUID']
    assert params[3]['WFInput']['Value']['OutputUUID'] == params[2]['UUID']
    assert params[3]['WFLocalOnly'] is True
    assert params[4]['WFSelectedApp'] == baseline.output_reference(params[0]['UUID'], 'Current App')
    assert len({p['UUID'] for p in params}) == 5
    assert shortcut['WFWorkflowInputContentItemClasses'] == []


def provenance_text():
    return '''# Fallback B serialization provenance

Reviewed by static download and plist parsing on 2026-11-11. No third-party
shortcut was imported, signed, or executed. Only the field structures described
below were reused; the third-party action sequences were not copied.

- Source: https://www.icloud.com/shortcuts/c849b4e9c27e492787a661a30de6b028
  Context: https://www.reddit.com/r/shortcuts/comments/1iq5k90/
  Unsigned plist SHA256: `1ceab5b013b7ba8b3b704d0f7f02bed9c86215b1b6da70bf6b327a976eb40bba`
  Confirmed: `is.workflow.actions.getcurrentapp` provides a `UUID` output;
  `is.workflow.actions.openapp` accepts `WFSelectedApp` as a
  `WFTextTokenAttachment` whose `Value` contains `Type = ActionOutput`,
  `OutputUUID = <Get Current App UUID>`, and `OutputName = Current App`.
- Source: https://www.icloud.com/shortcuts/7f69660bbdca41e19673df140ad335fe
  Context: https://www.reddit.com/r/shortcuts/comments/1hp6y15/
  Unsigned plist SHA256: `78a51a89b22c4db746f931c37fa25d4577d8b50022233463e36cbe5e65854b89`
  Confirmed: `getcurrentapp` has the explicit parameter
  `WFVisibleAppScope = Current`, alongside its output `UUID`.

These public exports establish serialization only. Their authors' reported
results are not evidence that this demo works on the user's iPhone. Fallback B
has not been imported or executed on a physical device. Selection cancellation,
Back Tap presentation, original-App detection, automatic return, retained input
focus, and behavior from the Home Screen remain unverified. No claim of
automatic paste is made.

B captures the current App before showing its chooser. The App stays only in a
per-execution magic variable and is never stored. The final Open App action runs
only if the preceding chooser and clipboard actions complete normally; there
is no try/finally, cancellation handler, persistent foreground tracking, or
hardcoded return App. Cancellation is expected to stop the native chooser's
workflow, which must be verified on iPhone.
'''


def main():
    shortcut = generate()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    path = OUTPUT / (NAME + '.shortcut')
    raw = plistlib.dumps(shortcut, fmt=plistlib.FMT_BINARY, sort_keys=False)
    path.write_bytes(raw)
    (OUTPUT / (NAME + '.review.plist')).write_bytes(plistlib.dumps(shortcut, sort_keys=False))
    # Round-trip parsing checks the authored bytes, not Shortcuts execution.
    validate(plistlib.loads(path.read_bytes()))
    (OUTPUT / PROVENANCE_FILE).write_text(provenance_text(), encoding='utf-8')
    manifest = {
        'name': NAME,
        'variant': 'B-capture-current-app-and-reopen',
        'unsignedFile': path.name,
        'sha256': hashlib.sha256(raw).hexdigest(),
        'actionIdentifiers': [a['WFWorkflowActionIdentifier'] for a in shortcut['WFWorkflowActions']],
        'fixtureCount': len(baseline.FIXTURES),
        'fixturesIdenticalToVariantA': True,
        'localClipboardOnly': True,
        'readsCurrentClipboard': False,
        'currentAppScope': 'Current',
        'currentAppLifetime': 'Per-execution ActionOutput magic variable only',
        'persistsCurrentApp': False,
        'clipboardContainsCurrentApp': False,
        'opensApps': 'Final action dynamically references the App captured at workflow start',
        'opensURLs': False,
        'networkActions': False,
        'fileActions': False,
        'scriptingActions': False,
        'asksForPersonalInput': False,
        'showsPostCopyAlert': False,
        'automaticPaste': False,
        'automaticReturnImplemented': True,
        'automaticReturnVerifiedOnIPhone': False,
        'shortcutSigned': False,
        'shortcutImported': False,
        'shortcutExecuted': False,
        'validationPerformed': ['Static action allowlist and variable-reference checks', 'Binary plist round-trip parsing'],
        'cancelBehavior': 'Expected native Choose from List cancellation stops execution; no cancellation return handler; unverified on iPhone',
        'serializationReferences': REFERENCE_EXPORTS,
        'referenceValidationScope': 'Only serialization was confirmed from public exports; no reference shortcut executed',
        'provenanceFile': PROVENANCE_FILE,
        'remainingValidation': [
            'Apple signing and import recognition of all five actions and magic-variable links',
            'Selected fixed text reaches the local clipboard',
            'Cancellation stops before Copy and Open App',
            'Back Tap on iPhone captures the originating App before chooser presentation',
            'Completion returns to the originating App and preserves its input focus',
            'Home Screen and unavailable originating-App behavior',
        ],
        'useCondition': 'Fallback only if physical-device variant A testing leaves the original App',
    }
    (OUTPUT / (NAME + '.manifest.json')).write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'file': str(path), 'sha256': manifest['sha256'],
                      'actions': manifest['actionIdentifiers'], 'shortcutExecuted': False}, ensure_ascii=False))


if __name__ == '__main__':
    main()
