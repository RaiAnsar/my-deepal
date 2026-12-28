# Publishing a My Deepal beta

Use `python3 tools/beta.py` for each public beta. Creating a release in the GitHub UI, running an old upload script or uploading a separate archive in Xcode skips this process. The command publishes GitHub source and the Android prerelease. Apple distribution and Worker deployment remain separate.

## Prepare

Use a trusted checkout with Git supporting `merge-file --object-id`, Python 3.10+, Gitleaks 8.30+, and GitHub CLI signed in to the publishing account. Use the [Android SDK and external signing key](COMMUNITY.md#building-the-android-client) for Android and Xcode with distribution access for iOS. ExifTool is required for changed artwork.

1. Update the Android version code and matching `1.0-betaN` in `android/AndroidManifest.xml`. For iOS, update `CURRENT_PROJECT_VERSION` in `ios/project.yml` and regenerate the Xcode project. Only increment the platforms you are releasing.
2. Write public Android release notes in a text file outside the checkout. Omit account details, codes, vehicle information and private links. Use a new, private output directory name outside the checkout.
3. Run the offline regressions and preview the exact candidate. Complete the project's normal review, beta tests and release approval before publishing.

```sh
python3 -B tools/test_beta.py
python3 tools/beta.py check --platform both --notes "$HOME/beta-notes.txt"
```

The preview reads GitHub and writes no remote refs. It can also check current source without version changes. For an Android-only release use `--platform android`. For iOS alone use `--platform ios` and omit `--notes`. All three modes include the current Worker and both app source trees.

Review the listed paths and the diff with `git diff origin/main <tree>` using the printed tree ID. Check overlapping edits for lost fixes, especially after restoring stashed work. Check the notes as well. The preview ID binds that tree, the selected tags and the notes. Copy it into the command below. Any changes require a new preview.

## Publish

```sh
python3 tools/beta.py publish --reviewed "PREVIEW_ID" --platform both --notes "$HOME/beta-notes.txt" --out "$HOME/my-deepal-release"
```

The command takes the public tree on GitHub and overlays source from `android/`, `ios/` and `service/`, including new source files in recognized locations. Local branches, unrelated commits, ignored deployment files, personal notes and other directories stay out. Release documentation and tooling updates go through separate reviewed commits. Keep private material out of source files and inspect changes yourself. Pattern checks cannot identify every form of personal information.

Gitleaks scans the candidate and release notes before the push. Additional checks cover known local credentials and new contact details, device and vehicle identifiers, support references, coordinates and local paths. A missing scanner, unexpected file, symlink, missing public source file or unrecognized finding stops publication. Fix the source and rerun. To remove a public file, review and publish that deletion separately first. For a changed image inspect the actual file and metadata, then pass its displayed digest with `--asset-sha256` on each invocation. Review each image separately.

The tool builds selected platforms from the scanned copy. It creates a single commit on the public parent, pushes main and the selected new tags atomically, and reads them back. Android tags use `v1.0.0-beta.N` for the built-in updater. iOS tags use `ios-v1.0-build.N`. The Worker is in that same commit. Existing tags stay in place. The Android prerelease starts as a draft. Only the verified signed `MyDeepal.apk` and `SHA256SUMS` are uploaded. The release links to that commit and its source ZIP.

Use the resulting `MyDeepal.xcarchive` for the existing TestFlight upload. Preserve the build number on export, verify processing and tester group availability separately. Deploy the Worker from the same reviewed source with private configuration only when authorized. Verify the GitHub assets, updater feed and website downloads before announcing an Android beta.

## Recovery

If the push succeeded but the draft or upload was interrupted, rerun the same command with `resume` in place of `publish`. Keep the same output directory, source and notes. The tool checks the receipt and remote refs and uploads only missing assets. It stops on conflicting assets. Never force a release tag. If nothing was pushed, fix the cause and publish to a fresh directory.

If public source has advanced, reconcile the three source directories with the new public main before retrying. A fresh checkout of public main works. A file reverting to an earlier public version requires separate review and publication. Keep the release directory private. It contains build products and a local verification receipt.
