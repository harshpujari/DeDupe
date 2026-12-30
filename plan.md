# DeDupe plan

This document describes what we are building, how it will work and in what order. Update it whenever a decision changes.

## Goal

Help Mac users clear duplicate photos and videos with confidence, by showing evidence that another copy exists before anything is removed.

**Who it is for:** people with years of photos spread across folders, phone backups, memory cards and external drives.

## Scope

| Feature | Version 1 | Later |
| --- | --- | --- |
| Folders and external drives | Yes | |
| Exact duplicate photos and videos | Yes | |
| Similar photos | Yes | |
| "Safe to delete?" check | Yes | |
| Offline drive memory | Yes | |
| Metadata rescue | Yes | |
| Plain reasons for each suggestion | Yes | |
| Live Photo and RAW + JPEG pairs | Flagged, never preselected | Handled as one item |
| Similar videos | | Yes |
| Short clip found inside a longer video | | Yes |
| Reclaiming space with APFS (Apple File System) clones | | Yes |
| Apple Photos library | | Yes |

**Not planned:** cloud accounts, general disk cleaning, or duplicate documents and music.

## Safety rules

These rules take priority over every feature. Each one needs automated tests.

1. Files are moved to the Trash, never deleted directly. If a drive has no working Trash, DeDupe refuses to remove files from it.
2. At least one copy in every group must stay, and it must be online and readable at the time of removal.
3. Just before removal, DeDupe checks that both the file being removed and the copy being kept are unchanged since the scan. If either has changed, it skips the file and says so.
4. Only exact duplicates can be preselected. Similar photos always need a manual choice.
5. An offline copy never justifies removal by itself. It is shown as information, with the date it was last seen.
6. A file that can't be read is reported as a problem, never treated as a duplicate or as safe.
7. Hard links and symbolic links to the same file are not counted as separate copies.
8. DeDupe does not look inside `.photoslibrary` packages, because changing files there can damage the library.
9. Files stored only in the cloud are skipped and listed, so a scan never triggers a large download.
10. The Trash is never scanned, so a file in it is never counted as a copy.

## How each feature works

### Exact duplicates

Each step runs only on files that still match after the previous one:

1. Group files by size.
2. Compare a hash of the first and last parts of each file.
3. Compare the full SHA-256 (Secure Hash Algorithm, 256-bit) hash.

Only a full hash match counts as exact.

### Similar photos

1. Create a small perceptual hash for each photo, after applying its rotation.
2. Use those hashes to find likely matches quickly.
3. Confirm likely matches with Apple's Vision framework, on the device.
4. Build each group around one reference photo that every member must match. This stops a chain of small differences from joining unrelated photos.

Burst shots are the main risk: they look alike but are different moments. Capture times will be used to label them as "taken seconds apart".

### "Safe to delete?" check

The user picks a folder or drive to check, and then the places where copies might be, such as a backup folder. Only those places and the remembered drives are searched, never the whole Mac.

- **For a folder,** a copy anywhere outside it is enough, because only the folder will be deleted.
- **For a whole drive,** a copy has to be on another physical disk, because everything on the drive will be erased.

Every photo and video gets one of these results:

| Result | Meaning |
| --- | --- |
| Verified copy | An identical file is in one of the chosen places, and was read during this check |
| Copy last seen | An identical file was on another remembered drive that was not part of this check, with the date it was last seen |
| Copy not on a separate disk (whole drives only) | An identical file exists, but on the same physical disk or on one that can't be identified |
| Similar only (with milestone 4) | Only a similar photo exists elsewhere, so the original would be lost |
| No copy | Nothing matching was found |
| Not checked | The file is unreadable, or is not a photo or video |

The overall answer is "all files have a verified copy" only when every file has the first result. Files that are not photos or videos are always listed, because erasing a drive removes them too.

When checking a whole drive, copies on another partition of the same physical disk do not count. Neither do copies in a disk image, because the image is a file that could be on the same disk.

Hashes from earlier scans are never used as proof. If anything in the folder changes during the check, the answer is "not safe" and the check has to be repeated.

The Trash, empty files and files that macOS or Windows make for themselves are left out of the result.

### Offline drive memory

DeDupe keeps a local catalogue of scanned drives: file paths, sizes, dates and hashes. Drives are recognised by their volume identifier, not their name. Users can remove a drive from the catalogue at any time.

A copy can only be recognised if its hash is known. DeDupe therefore reads every photo and video on external drives by default, and users can turn this off. On later scans it reuses the hashes of files whose size, date and file number are unchanged.

Thumbnails of files on unplugged drives may be added later.

### Metadata rescue

1. Compare the copy being kept with the other copies in its group.
2. Offer to fill in a **missing** capture date or location. Existing values are never overwritten.
3. If copies disagree, show the values and let the user choose.
4. Write the change to a temporary copy, check that the image itself is unchanged, then replace the file. The previous version goes to the Trash.

Where a format can't be updated without re-compressing the image, DeDupe writes the details to an XMP (Extensible Metadata Platform) sidecar file instead.

### Plain reasons

Every match says why the files were grouped, and every suggestion says why that copy should stay. For example: "Same photo, but this copy is 4 times smaller and has no date."

For exact duplicates, suggestions prefer, in order: a file that belongs to a Live Photo or RAW pair, a name that doesn't look like a copy, a folder that doesn't look like a copy, the earliest date, then fewer nested folders.

For similar photos, they will first prefer higher resolution, less compression and more complete metadata.

## Technical design

| Area | Choice | Reason |
| --- | --- | --- |
| Language and interface | Swift and SwiftUI | Native Mac look and performance |
| Minimum system | macOS 14 | Current SwiftUI features without supporting old systems |
| Hashing | CryptoKit | Built in and fast on Apple silicon |
| Photo matching | Perceptual hash and Vision | Runs on the device |
| Reading and writing photo data | ImageIO | Built in, supports HEIC (High Efficiency Image Container) and many RAW formats |
| Video details | AVFoundation | Built in |
| Catalogue | The SQLite that comes with macOS | Handles large libraries and needs no extra packages |
| File access | App Sandbox with user-selected folders | The app only sees what the user picks. Security-scoped bookmarks keep that access between launches |

The code is split in two so that the risky logic can be tested without the interface:

```text
DeDupe/
├── DeDupeCore/        Swift package: no interface code
│   ├── Scanning       Finds files and applies the skip rules
│   ├── Matching       Exact and similar matching
│   ├── Catalogue      Database and offline drives
│   ├── WipeCheck      "Safe to delete?" results
│   ├── Metadata       Reading and rescue
│   └── Removal        Safety checks and moving to the Trash
├── DeDupeApp/         SwiftUI app
├── DeDupe.xcodeproj   Xcode project
├── design/            App icon source
├── README.md
└── plan.md
```

## Milestones

Each milestone ends with something that can be run and tested.

### 1. Foundation
- [x] Scan chosen folders and list photos and videos
- [x] Apply the skip rules for links, photo libraries, cloud-only files and the Trash
- [x] Confirm that the app builds and runs on a Mac
- [ ] Confirm that the automated build passes on GitHub

**Done when:** a scan of a test folder lists the right files and explains each skipped one. Files that aren't photos or videos are only counted.

### 2. Exact duplicates and safe removal
- [x] Three-step exact matching
- [x] Review screen with a preview, every location and a plain reason
- [x] Move to Trash with all safety checks
- [x] Confirm matching and the Trash on a Mac
- [ ] Confirm the Trash on an external drive

**Done when:** every safety rule that applies to removal has a passing test.

### 3. Catalogue and "Safe to delete?"
- [x] Save scans and reuse hashes for unchanged files
- [x] Recognise drives when they are plugged in again
- [x] Wipe check with an exportable report
- [x] Remember the folder list between launches, including folders on unplugged drives
- [ ] Confirm all three with a real external drive

**Done when:** the check gives the right result for each row in the results table, on real drives.

### 4. Similar photos
- [ ] Perceptual hash and Vision matching
- [ ] Side-by-side previews
- [ ] Groups built around a reference photo
- [ ] Labels for burst shots and linked pairs

**Done when:** accuracy on a labelled test set is measured and published in the repository.

### 5. Metadata rescue
- [ ] Test which formats can be updated without re-compressing
- [ ] Fill in missing dates and locations
- [ ] Sidecar files for the remaining formats

**Done when:** tests confirm that the image data is unchanged after a rescue.

### 6. First release
- [ ] Accessibility, keyboard shortcuts and empty states
- [ ] Performance test on a large library
- [x] Licence
- [ ] Contribution guide and release build

## Risks

| Risk | Response |
| --- | --- |
| A bug removes something important | Safety rules, tests, Trash only, and a final check before removal |
| Different photos are grouped as similar | No automatic selection, plus a measured test set |
| Large libraries are slow to scan | Hash only likely matches, reuse saved results, allow pause and resume |
| A drive is unplugged during a scan | Save progress and mark the scan as incomplete |
| Removal frees less space than expected | Show space as an estimate, since the Trash must be emptied and APFS clones already share storage |

The wipe check reads every file that could have a copy in full, so it will be slower than a normal duplicate scan. The app should say so before it starts.

## Decisions made

- **Licence:** MIT.

## Open decisions

- **Distribution:** a paid Apple Developer account allows notarised builds that open without a security warning.
- **Name:** check that "DeDupe" is free to use before the first release.
