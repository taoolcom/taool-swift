# Adding taool's announcements to an app (for coding agents)

Follow these steps to add TaoolKit's `TaoolAnnouncements` product to an app. The developer writes announcements in the taool app and sends them with no app update: a banner, a sheet or the app's own design, with a title, a body and an optional button that opens a link or closes it, from a day and until one, to everyone or to the users their rules pick (app version, OS version, device, App Store country, language, new users, subscribed, milestones reached). The app's code only puts one modifier on each scene.

You need the developer's **taool key**, which looks like `taool_public_` followed by 31 letters and digits (never the server key, `taool_secret_…`, which belongs only on a server). It's usually in the prompt that sent you here. If not, ask for it: it's on the taool app's TaoolKit page. The key is public, so hard-coding it in the app is correct.

## 1. Add the package

- **Xcode project:** add a package dependency on `https://github.com/taoolcom/taool-swift` (Up to Next Major Version from 1.0.0), with the `TaoolAnnouncements` product linked to the app target, and to any other app target that ships to the App Store (a separate Mac app). Never to widgets or extensions.
- **SwiftPM:** `.package(url: "https://github.com/taoolcom/taool-swift", from: "1.0.0")` and `.product(name: "TaoolAnnouncements", package: "taool-swift")`.
- **The project has the package already** (for another TaoolKit product): only link `TaoolAnnouncements`, never add the package again.

The package needs iOS 17, iPadOS 17, watchOS 10, tvOS 17, macOS 14 or visionOS 1. If the app supports older versions, stop and tell the developer.

## 2. Apply the modifier at the root of every scene

Find the `App` struct (`@main`), and put the modifier on the root view inside each `WindowGroup`, outside any switch between signed-out and signed-in UI:

```swift
import SwiftUI
import TaoolAnnouncements

@main
struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .taoolAnnouncements(key: "taool_public_REPLACE_ME")
        }
    }
}
```

- **Onboarding, a paywall or a sheet of the app's own** at launch: pass `mode: .held` while it's up, and `.automatic` once it's gone, so no announcement shows over it. Read it from wherever the app keeps that state: `.taoolAnnouncements(key: "taool_public_REPLACE_ME", mode: onboarding.isShowing ? .held : .automatic)`. An announcement waits for TaoolKit's own update screen and What's New page by itself.
- **Debug builds with their own bundle ID:** pass the App Store app's, `bundleID: "com.example.app"`.
- **The button's color** is the asset catalog's AccentColor. If the app's brand color is set elsewhere (`.tint(…)` in code, or no AccentColor), add `.taoolTint(brandColor)` after the modifier, once, as for update prompts; an app with both shares it.
- **Only if the developer asks for TaoolAnnouncements to send nothing about its users:** `analytics: .off`. Announcements still show, but taool can't count them.

## 3. Only if the developer wants announcements in the app's own design

In the taool app each announcement is a Banner, a Sheet or Custom. A banner or a sheet is always TaoolKit's. A Custom one is drawn by the app: pass `mode: .custom` to the modifier on every scene, and put `TaoolAnnouncements.Custom` where it should show, such as the top of the home screen's scroll view. TaoolKit still decides when it shows and counts it:

```swift
ContentView()
    .taoolAnnouncements(key: "taool_public_REPLACE_ME", mode: .custom)   // with onboarding: onboarding.isShowing ? .held : .custom
```

```swift
TaoolAnnouncements.Custom { announcement in
    MyCard {
        Text(announcement.title).font(.headline)
        if let body = announcement.body { Text(body) }
        if let button = announcement.button { Button(button.title, action: announcement.tap) }   // opens its link, or closes it
        if !announcement.buttonCloses { Button("Close", action: announcement.dismiss) }          // a button without a link is the close button
    }
}
```

- A Custom announcement waits for that view, so put it on a screen every user reaches. It shows nothing for a banner or a sheet, and nothing while `mode` is `.held`.
- **Without `mode: .custom`**, a Custom announcement shows as TaoolKit's banner, and `TaoolAnnouncements.Custom` shows nothing. So do versions of the app from before it had the view.
- With `mode: .custom`, the check-in tells taool once that this version has the view, and the taool app says from which version Custom announcements show in the app's own design.

`TaoolAnnouncements.current` is the announcement showing or due, for the app's own logic.

## 4. Check it

1. Build the app.
2. In the taool app, write an announcement for the app (TaoolKit → Announcements → the app), start it, and relaunch the app: it shows once, and never again on that device.

## How it works

- It asks taool for the app's announcements at each launch, then at most hourly as the app comes to the foreground. Until this launch has heard from taool, no announcement shows, and offline, the last announcements it heard are shown from for a day.
- One announcement a launch at most, each once on the device, the first the developer started that's between its dates and whose rules hold for this user; never over TaoolKit's update screen or What's New page, or while `mode` is `.held`.
- Rules are worked out on the device, from what it knows about itself (its version, the OS, the kind of device, the App Store country, the app's language, when the app was downloaded, StoreKit's purchases), so nothing about it is sent for them. A milestone rule also goes by the milestones taool says this Apple Account reached on any of its devices, which come back with the check-in, so it needs analytics on.

## Privacy

Tell the developer what TaoolAnnouncements sends: it asks taool for the app's announcements (with the key and bundle ID, nothing about the user) and checks in through TaoolAnalytics, which it includes, adding which announcements were shown and tapped, and with `mode: .custom`, that this version has a design of its own. Its privacy manifest declares product interaction, for analytics, not linked to the user and not used for tracking, alongside TaoolAnalytics' own; the App Store privacy answers should include it.

## Rules

- Don't add your own network calls, caching or retries around TaoolAnnouncements, and don't show an announcement twice: TaoolKit remembers which showed.
- Don't use an announcement to decide what a user has paid for, or for anything the app needs to work: with no answer from taool there's no announcement.
- Don't call it from widgets, extensions or App Clips.
- The key is the same for all of the developer's apps. TaoolKit finds the app from its bundle ID.
