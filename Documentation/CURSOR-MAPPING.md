# Theme overview and cursor mapping

Click the theme heading at the top of the role sidebar to open its overview.
Pixel style and overall theme size live here, together with rename, Gallery and
Mousecape export, whole-theme deletion, and the separate mapping window.
Role-specific animation and hotspot controls remain in each role page.

The assignment list groups macOS cursor slots by purpose. Text and
vertical text, open and closed hands, pointing and drag-link cursors, column and
row resizing, and individual frame-resize directions stay separate. Only names
for the same OS slot are aliases. The current catalog contains 46 destinations;
legacy slots without a public descriptive name retain their system number.
Preview artwork is generated once from the local read-only macOS PDF cursor
files and cached by OS version. The compact bundled `NativeCursorPreviews.plist`
supplies fileless glyphs and compatibility fallbacks. All 46 references remain
independent of the live registration bank, NSCursor accessors and theme recovery
journals; running another theme cannot change them. Generation runs on a utility
worker without network access, new permissions or polling. A system/recipe
change or invalid cache rebuilds it. Generated previews retain up to 192 pixels
per edge, all native frames (including Wait's 30 preview frames) and a shared
visible-content crop per animation. See the resource provenance note for the
64-pixel compatibility fallback and source details.
The display crop never changes source artwork or live hotspots. These images
are preview-only and do not participate in cursor registration or restoration.
Dark appearance gives native images a light preview stage so black system glyphs
remain readable without recoloring them. An unavailable image is identified instead of substituting
an unrelated cursor.

Each card represents one retained material, including Windows-only and
unclassified assets. Click the card, any small cursor icon, the overflow count
or the plus button to edit its assignments. The selected cursors scroll with
the list. Clicking a selected row removes the pairing. The blue label beside
a paired candidate names its current material. Selecting it moves the slot.
The main search includes paired cursor names. The detail search supports
names, uses, Pinyin, initials and approximate spelling. Click a field or press
Command-F to start typing. Escape clears the query or closes the picker.

The sidebar shows one row per source. Choosing an unassigned row opens its
picker without creating a binding. Repeated requests work with the mapping
window already open. The material preview follows the Normal version chosen
in the sidebar. Card sizes ignore custom theme and role scale. The preview
fits the visible union of animation frames to a shared stage. Factors within
2% of the smallest member use that smaller factor in logical points.

Use the info button to reopen the first-use guide. Undo and Redo retain up
to 64 changes. Restore Defaults resets the imported assignments for retained
materials and is undoable. It preserves role settings. Deleted materials cannot
be recovered by resetting. Closing an edited draft asks before discarding it.

One theme role owns the settings for all native cursors paired with it.
Size, hotspot, idle delay, click phases, animation frames and variants travel
with the material, including when it temporarily has no assignments.
The archive retains native identifiers for compatibility. Runtime recognition
and motion clocks still distinguish native slots. Earlier archives with
divergent settings use the first destination shown by the sidebar for playback
and when saving the mapping. Simply opening the picker leaves the archive intact.

Add Another Variant copies a clip from a file or another theme into the
selected animation state and selects it. The previous variant and its edits
stay available. The role keeps its other states, size and pairings.
Use Append Frames below the timeline to extend the selected state.

Undo beside Hotspot and Size restores the last change to the coordinates
and dimensions together. It leaves other settings and frames intact.
Loop is stored with the selected clip in a Gallery archive. Older clips
loop in Normal, Idle and Hold and play once in Press and Release.
An explicitly looping Press continues until mouse-up, taking precedence
over Hold. A looping Release ends on input or when Idle starts.
For a non-looping animated Wait cursor, Gallery uses the busy-state
overlay because the system repeats native Wait strips automatically.

Add Role in Theme Actions imports material into a new, unassigned role.
Import one or more states in any order. The first populated row supplies
the role name from its file. Without Normal, its first frame also serves as
a static resting cursor. Choose Continue to Pairing to open the new role's
picker. When all five states are present, the picker opens automatically.
Cancelling before completion leaves the theme untouched.

Unbound destinations retain their original OS cursor. The editor shows
destinations marked as native in older archives as unpaired. Pairing them
again enables the assigned material when saved.

Save requires a change to the pairings and at least one remaining binding.
If destinations are unpaired, a first sheet lists them and
asks whether to continue with native cursors. A separate second sheet appears
only when unused sources remain, offering Keep and Save, Delete and Save, or
return to editing. Delete and Save requires explicit confirmation after a
warning about permanent removal. Cancel returns to the list of unused materials.
A complete mapping with no unused sources saves directly. The two review
sheets use 600 × 540 pt with scrolling rows to keep the parent window stable.
Deleting removes unused sources from the current theme's local archive and
omits unreferenced PNG data on encoding. Shared images and a referenced custom
cover remain. The automatic cover uses the first normal frame from Arrow,
falling back to the first available role if Arrow is absent.
Original imported installers, archives and folders, and other
themes, are never changed. The portable archive deduplicates image bytes across
source roles and their native slots.

Cards animate on hover. The open picker plays its material and the hovered
native cursor. Animation pauses for inactive or hidden windows, guides and
save sheets. Reduced Motion disables the zoom and slide effects. Decoding
and shadow rendering use a window-local actor with a 128-image / 24 MiB cache,
released on close.

Run `bash Scripts/check.sh` and `bash Scripts/mapping-check.sh` for archive
migration, compaction, role settings, variant limits, search, assignment
history, save prompts, stale and active theme guards, preview cache and
native artwork checks. The mapping harness uses a temporary library and a
runtime spy. Check both languages, appearance changes, scrolling, first use
and both confirmation sheets before release.

Version 1.1.0 uses a separately backed-up, at-most-24-frame Wait resource; its restore
is an explicit approximation of the original 30-frame cycle. Read-only mapping
previews continue showing all 30 original frames. See WAIT-OVERLAY.md for the
accepted isolated test and recovery limits. These
UI references are never used as restoration resources.

Cursor tooltips include the public AppKit name or the raw native identifier.
The inverted I-beam uses the captured red square from the system reference.
See Apple's [NSCursor reference](https://developer.apple.com/documentation/appkit/nscursor/).

Whole-theme and role size previews use actual cursor geometry with a 136 pt
base canvas, expanding as needed up to 256 pt.
