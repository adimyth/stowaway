# Getting Stowaway onto TestFlight and the App Store

## What only the account owner can do
1. Enrol in the Apple Developer Program (US$99 a year): https://developer.apple.com/programs/enroll/ or the Apple Developer app on the iPhone. Enrol as an individual unless the app must appear under a company name (a company needs a D-U-N-S number and takes longer).
2. When the membership is active, sign in at https://appstoreconnect.apple.com and accept the agreements.
3. In Xcode > Settings > Accounts the paid team appears beside the personal one. Put its team id in `Local.xcconfig`.

## Then, in order
1. App Store Connect > Apps > + > New App: platform iOS, name "Stowaway" (must be free on the store; have a second choice ready), bundle id as in `Local.xcconfig`, SKU anything.
2. Archive and upload with Xcode 26 (Product > Archive > Distribute App > App Store Connect).
3. TestFlight > Internal Testing: add up to 100 people from your team by email. No Apple review; the build is usable minutes after processing.
4. TestFlight > External Testing: a public link for up to 10,000 people; the first build needs Beta App Review.
5. App Store: fill in the listing below, attach the build, submit for review.

## Listing text (draft)
- **Name:** Stowaway
- **Subtitle (30 characters at most):** Meeting notes, all on device
- **Promotional text:** Press record, put the phone away. Transcript, speakers and summary are made on your iPhone. No account. Nothing leaves the device.
- **Description:**
  Stowaway turns the iPhone you already carry into a meeting recorder.

  Tap once and put the phone away: it keeps recording with the screen locked. When you stop, you get the audio, a transcript you can tap to replay, who said what, and a summary with key points and to-dos.

  Everything happens on the phone. There is no account, no server and no subscription, and it works in airplane mode.

  • Records in the background with the screen off
  • Transcribes 26 languages, including Hindi and English mixed in one sentence
  • Tells speakers apart and learns your voice
  • Summary, key points and to-dos for every recording
  • Ask a question across all your recordings
  • Export as PDF or plain text

  Please tell people before you record them.
- **Keywords:** meeting,notes,recorder,transcribe,transcript,voice,offline,private,hindi,summary,minutes
- **Category:** Productivity (secondary: Business)
- **Age rating:** 4+

## App Privacy answers
- Data collection: **Data Not Collected**.
- Privacy policy URL: the public address of `PRIVACY.md`.

## Notes for App Review (draft)
- Records the microphone in the background (UIBackgroundModes: audio); iOS shows the recording indicator throughout, and the app shows a consent notice before the first recording.
- All processing is on device. The optional summary model (3.1 GB) is downloaded only when the user taps the button in Settings, which states its size.
- No sign-in is needed to review the app.

## Still to do before submitting
- Language models are bundled (the app is about 470 MB). Bundle a core set and download the rest on demand to bring it under 200 MB.
- Screenshots (6.9-inch iPhone) and an app icon in an asset catalog at 1024 px.
- Decide on the summary model for the store build.
- From April 2027 uploads need Xcode 27, which needs macOS Tahoe.
