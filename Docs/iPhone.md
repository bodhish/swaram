# Test Swaram on iPhone

Use Xcode to install a development copy on your own phone. For Achan, a private TestFlight invitation lets him install updates without connecting his iPhone to a Mac. The download on this Mac is a source project. Opening the ZIP in Files on an iPhone won’t install the app.

## First test on your iPhone

1. On the Mac, install [Xcode from Apple](https://apps.apple.com/app/xcode/id497799835) and open it once. Install iOS support when prompted. In **Xcode → Settings → Apple Accounts** sign in with your Apple Account.
2. Open **Swaram.xcodeproj** on the Mac. If you are using the ZIP, unzip it first. Allow Xcode to resolve the pinned TinyASRSwift dependency over the internet. Swaram includes the speech model.
3. Click the blue **Swaram** project in the sidebar, then **Targets → Swaram → Signing & Capabilities**. Leave automatic signing enabled and select your **Team**. A free **Personal Team** works for your own test. If Xcode says the bundle ID is unavailable, pick a unique one before your first install. Keep it consistent for updates.
4. Connect and unlock an iPhone with iOS 17 or later. Trust your Mac when prompted. Select the phone beside the **Swaram** scheme in Xcode’s toolbar.
5. Follow Xcode’s pairing prompt. On the phone, go to **Settings → Privacy & Security → Developer Mode**, turn it on, restart and confirm. This setting appears after pairing starts. See [Apple’s Developer Mode guide](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device/).
6. Press **⌘R** in Xcode. When Swaram opens on the phone, grant microphone access on the first recording. To test without the debugger attached, stop the run in Xcode and launch Swaram again from the iPhone Home Screen.

**Free signing lasts seven days.** Run the same project again with the same team and bundle ID to renew it. Keep the installed app in place. Export important audio first, especially before changing signing teams, switching to TestFlight or removing the app. See [Apple’s account limits](https://developer.apple.com/help/account/basics/about-your-developer-account) and [running on a device](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices).

## Invite Achan privately

This route requires an [Apple Developer Program membership](https://developer.apple.com/programs/). The program lists US$99 per year or local pricing. Achan only needs the free TestFlight app.

1. Select the enrolled team in Xcode. Create an iOS app record for Swaram in [App Store Connect](https://appstoreconnect.apple.com/) using the matching bundle ID.
2. Choose a physical iOS destination and use **Product → Archive**. In Organizer choose **Distribute App → App Store Connect** and upload a build that allows external testing. Avoid the internal-only distribution option. See [Apple’s distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases).
3. In **App Store Connect → Apps → Swaram → TestFlight**, fill in the requested test information and review contact, and complete the build’s compliance questions. Create an internal group first if needed, then an external group called **Family**.
4. Add the build, submit it for beta review, and enter Achan’s email as an external tester in that group. Use a private email invitation. The first external build requires review. When approved, notify testers if automatic notification is off. See [inviting external testers](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/).
5. Achan installs [TestFlight](https://apps.apple.com/app/testflight/id899247664) on his iPhone, opens the invitation there, taps **View in TestFlight**, then **Accept → Install**. He can turn on automatic updates. No Developer Mode or developer account is needed on his phone.

[Each TestFlight build lasts up to 90 days](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/). Upload an updated build with a higher build number before the previous one expires. This beta can stay private. Each phone has its own local library. To send you a particular recording, Achan opens that speech and selects **Share → Share audio**.

## First recording

Before a long speech, test at the intended recording distance. In Settings, check that background recording and live transcription are enabled. Record a minute of Malayalam with an English phrase. Lock the phone for part of it, then unlock and finish. Confirm the audio continues across the lock, the transcript finishes and the **Read** button opens the full text. Play a summary passage and save a backup via **Share → Share audio → Save to Files**. Very short clips or greetings may have no summary.

### അച്ഛനുള്ള കുറിപ്പ്

സ്വരം തുറന്ന് മൈക്ക് ചിഹ്നത്തിൽ തൊടുക. ആദ്യമായി ചോദിക്കുമ്പോൾ മൈക്ക് ഉപയോഗിക്കാൻ അനുമതി നൽകുക. സമയം കൂടുന്നുണ്ടെന്ന് നോക്കുക. പശ്ചാത്തല റെക്കോർഡിങ് ഓണാണെങ്കിൽ ഫോൺ ലോക്ക് ചെയ്താലും റെക്കോർഡിങ് തുടരും. പ്രസംഗം കഴിഞ്ഞാൽ ആപ്പ് തുറന്ന് **പൂർത്തിയാക്കുക** തൊടുക. എഴുത്ത് തയ്യാറായാൽ **വായിക്കുക** തൊടുക. ഏതെങ്കിലും ഖണ്ഡികയിൽ തൊട്ടാൽ അവിടെനിന്ന് കേൾക്കാം. പ്രധാനപ്പെട്ട പ്രസംഗങ്ങളുടെ ഓഡിയോ ഫയൽ വേറെയും സൂക്ഷിക്കുക.
