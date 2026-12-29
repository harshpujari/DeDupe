<img src="design/AppIcon.svg" alt="" width="128">

# DeDupe

**The duplicate finder that proves it's safe to delete.**

DeDupe is a free, open-source macOS app that finds duplicate photos and videos in your folders and external drives, and helps you remove the extras without losing anything you care about.

> **Status: early development.** The app can find exact duplicates and move the extras to the Trash. There is nothing to download yet, so you need to build it yourself, and you should try it on copies of your photos first. The design and milestones are in [plan.md](plan.md).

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
- Xcode 16 or later, to build from source

## Building

1. Open `DeDupe.xcodeproj` in Xcode.
2. Choose **Product > Run**.

To run the tests:

```sh
swift test --package-path DeDupeCore
```

## Contributing

The project is at an early stage, so feedback on [plan.md](plan.md) is the most useful contribution right now. Please open an issue to discuss an idea before starting work on it.

## Licence

DeDupe is available under the [MIT licence](LICENSE).
