# Dynamic shortcut serialization provenance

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
6. Compiled companion metadata, reviewed on 2026-11-11:
   `build/ios-keyboard-20261111/unsigned/MobileAutoFillDemo.xcarchive/Products/Applications/小贴填充演示.app/Metadata.appintents/extract.actionsdata`
   SHA256 `d3fcced1edaf98045c09835f5fb330b2c371e65ae42bef45fc8827e604b75aae`.
   The compiled identifier is exactly `GetRecentClipsIntent` (qualified Swift
   type `XiaotieFillDemo.GetRecentClipsIntent`). Parameter `limit` is nonoptional,
   is not connected as the intent's primary input (`isInput = false`), has
   primitive type identifier 2 and an explicit integer default of 30. Output
   is an array with primitive element type identifier 0, consistent with the
   source's `[String]`; `openAppWhenRun = false` and `authenticationPolicy = 2`.
   Archived App `Info.plist` independently confirms bundle identifier
   `dev.xiaotie.autofilldemo`, display name `小贴输入法演示`, version 0.2.0 / 3.
   These fields agree with the generated descriptor and explicit `limit = 30`.
   Team `DWC76J37VD` is supplied by the signing configuration; this unsigned
   archive does not yet have a signed Team value. Device-side parameter
   resolution, import recognition, and execution are still unverified.

These checks establish field serialization and source/compiled-metadata
agreement only. At this review the dynamic shortcut has not been signed,
imported, or run on the user's iPhone. The generator's original source-only
snapshot is superseded for compiled metadata by this manifest and provenance
review; regenerating artifacts will require repeating the metadata review.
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
