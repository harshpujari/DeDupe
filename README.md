# DeDupe

**The duplicate finder that proves it's safe to delete.**

DeDupe is a free, open-source macOS app that finds duplicate photos and videos in your folders and external drives, and helps you remove the extras without losing anything you care about.

> **Status: planning.** There is no app to download yet. The design and milestones are in [plan.md](plan.md).

## Why

Most people don't leave duplicates on their disks because they can't find them. They leave them because they aren't sure what is safe to delete. DeDupe is built around that question: before you remove a file or erase a drive, it shows you where the other copies are.

## Planned for version 1

- **Exact duplicates:** finds photos and videos whose contents are identical, whatever they are named.
- **Similar photos:** finds resized, re-compressed and lightly edited versions of the same photo.
- **"Safe to wipe?" check:** point it at an old drive or memory card to see which files have no copy anywhere else.
- **Offline drive memory:** remembers the drives you have scanned, so it can tell you a photo is also on a drive that isn't plugged in.
- **Metadata rescue:** when the best-looking copy is missing its date or location, fills those in from another copy.
- **Plain reasons:** every match and every suggestion says why, in one sentence.

Similar-video matching and Apple Photos library support are planned for later versions.

## Our promises

- **Nothing is deleted permanently.** Files go to the Trash, and only after you confirm.
- **At least one copy always stays.** DeDupe won't let you remove every file in a group.
- **Similar is not the same as identical.** Similar photos are never selected for removal automatically.
- **Everything stays on your Mac.** No account, no uploads, no tracking.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode, to build from source

Build instructions will be added with the first code.

## Contributing

The project is at the design stage, so feedback on [plan.md](plan.md) is the most useful contribution right now. Please open an issue to discuss an idea before starting work on it.

## Licence

To be chosen before the first release. See the open decisions in [plan.md](plan.md#open-decisions).
