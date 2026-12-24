# Fallback B serialization provenance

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
