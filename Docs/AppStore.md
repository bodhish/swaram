# Swaram release checklist

For a first public release, the project targets iPhone on iOS 17 and later. These checks cover the current local recorder, file importer, TinyASR transcripts, reader and optional on-device English summaries. Treat the list below as pending until you have evidence for the exact signed build. Only Apple can approve a submission.

## 1. Publish and verify the website

Connect the public repository `bodhish/swaram` to [Cloudflare Pages](https://developers.cloudflare.com/pages/framework-guides/deploy-anything/). Select branch **main**, framework **None**, build command **exit 0** and output directory **site**. Keep the root at the repository root. Add **swaram.bodhish.in** in [Custom domains](https://developers.cloudflare.com/pages/configuration/custom-domains/) and follow the DNS prompt. Serve the site without analytics, email obfuscation or injected scripts. The site has a strict content security policy.

- [ ] Verify that **hey@bodhish.in** accepts support requests. Confirm the publisher, website hosting and email handling in the privacy policy. Update the shared source at `App/Resources/Swaram.json` and run `python3 Scripts/site.py` after changes. Rebuild the app if the bundled copy changes.
- [ ] Run `python3 Scripts/site.py --live` and open these URLs on a phone without signing in. Confirm the email link, language switcher and questions work.

| Language | Support URL | Privacy policy URL |
| --- | --- | --- |
| English | https://swaram.bodhish.in/ | https://swaram.bodhish.in/privacy/ |
| Malayalam | https://swaram.bodhish.in/ml/ | https://swaram.bodhish.in/ml/privacy/ |

## 2. Build, sign and inspect

- [ ] Use a paid Apple Developer Program team, confirm the app name is available, register the final bundle ID and create the matching App Store Connect record. The current ID is `in.bodhish.Swaram`. Keep signing credentials out of Git.
- [ ] Use the latest supported Xcode and iOS SDK. Apple [currently requires Xcode 26 and the iOS 26 SDK or newer](https://developer.apple.com/news/upcoming-requirements/). The [next minimum is iOS 27 SDK in April 2027](https://developer.apple.com/app-store/submitting/). The SDK and deployment target are independent.
- [ ] Run `Scripts/check.sh`, `python3 Scripts/check-project.py`, `python3 -B Tests/test_packaging.py`, `python3 Scripts/site.py --check` and `Scripts/ios-archive.sh`. The last command creates an unsigned Release archive using the device SDK. CI repeats these checks without access to signing credentials.
- [ ] In Xcode, choose the enrolled team and a physical iOS destination, then **Product → Archive**. Run `Scripts/verify-release.sh "/path/to/Swaram.xcarchive"` on the signed archive. Check the actual version, build number, team, entitlements, bundle ID, icons, warnings, crash symbols and privacy report in Organizer. Choose **Validate App**. Resolve all issues before distribution.
- [ ] Review the [privacy manifest requirements](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files). The app reads local file metadata and metadata for picker-selected files, checks free space, shows recording time left and stores preferences. TinyASRSwift 0.3.0 statically links Rust code that reads the bundled model files. The pinned upstream package has no manifest of its own. Swaram includes a [separate integration declaration](../App/Resources/TinyASRPrivacy.bundle/PrivacyInfo.xcprivacy) for this use. Verify the SDK file-access declaration and the final linked imports in Xcode’s privacy report. Recheck on every dependency change.
- [ ] Confirm distribution rights for code, models, artwork, audio and store images under [guideline 5.2](https://developer.apple.com/app-store/review/guidelines/#intellectual-property). Check the [model license](https://huggingface.co/TelegramMessenger/TinyASR/blob/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/README.md#license), [notices](../App/Resources/Notices.txt), [Rust notices](../App/Resources/RustNotices.html) and [artwork](Artwork.md). The MIT license covers Swaram’s own code.

## 3. Test on actual devices

Use a release build with the debugger disconnected. Record device, OS, build number, pass or fail, and any issue privately. Start with a short test, then run a full-length rehearsal. Use authorized test audio.

- [ ] Fresh install and upgrade. Check the old library, audio, corrections, summaries, search and saved reading positions.
- [ ] Deny the microphone, import an audio file, grant access in Settings, then start recording. Verify the app never records before a deliberate tap. Check the active timer, recording label, level meter, system microphone indicator and Pause and Finish controls.
- [ ] With background recording on, lock the phone, change apps, unlock, pause and resume. Repeat with background recording off. Verify the exact recorded intervals. Try incoming calls, headphones disconnecting, a media interruption and low storage. Check playback and recovery after relaunch.
- [ ] Test several hours on battery. Check thermal behavior, storage growth, final duration, waveform, audio across screen locks, transcript timestamps, mixed English phrases and summary links. Keep the app open for the final transcription. Test cancellation and recovery on a disposable sample.
- [ ] Try offline use, disabled Apple Intelligence and an older device. Check English and Malayalam controls, VoiceOver labels, the largest text settings, compact iPhones, recent iPhones and iPhone compatibility mode on iPad. Only claim accessibility features verified across the whole app.
- [ ] Test reader themes, suggestions after edits, exporting, cancelling Share, deleting a speech and re-opening the library. Confirm the private content stays local until the user chooses to share. Verify site links, mail and license access.

## 4. Complete App Store Connect

- [ ] Check the [listing copy and review notes](Listing.md), add a monitored review email and phone number in App Store Connect, and choose pricing, territories, copyright and release timing. No demo credentials are required.
- [ ] Capture genuine [iPhone screenshots](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) for both languages. Show a recording, summary and reader with fictional or permission-cleared material. Use a supported portrait size such as 1320 × 2868. The README images are macOS previews. Keep real family recordings and personal information out of the listing.
- [ ] Complete the [age-rating questionnaire](https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating/) for this build. Check content rights, local recording laws and all [regional declarations, including EU trader status](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements).
- [ ] Review [Apple’s app privacy definitions](https://developer.apple.com/app-store/app-privacy-details/). **Data Not Collected** is the intended response if the signed build and all dependencies match the reviewed local-only behavior. Verify via the privacy report and network testing. Review voluntary support email and website handling separately. Reassess if analytics, hosted AI, synchronization or accounts are added.
- [ ] Complete [export compliance](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/) after reviewing the final linked app and dependencies. The project leaves the export declaration unset for the publisher. No third-party advertising, purchases, social feed, account signup, remote model service or paywall is present.
- [ ] Upload to TestFlight, complete the device checklist and fix any regressions. Verify the selected build number and metadata before submitting. Read [Apple’s current review guidelines](https://developer.apple.com/app-store/review/guidelines/) again, especially 1.5, 2.1, 2.3, 2.4, 2.5.4, 2.5.14, 4.2, 5.1 and 5.2. Beta review and App Store review are separate.
