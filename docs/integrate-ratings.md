# Adding taool's rating prompts to an app (for coding agents)

Follow these steps to add TaoolKit's `TaoolRatings` product to an iOS, iPadOS, macOS or visionOS app. It asks for an App Store rating at the moments the app names as good, by rules the developer sets in the taool app with no app update: how it asks (the App Store's prompt, or a banner whose Rate opens the App Store's page for writing a review), which moments ask, who's asked (subscribers, users who reached a milestone, a country…), how many days after install, how many sessions in, how many versions apart. It never asks after an error the app reports. The rules are the taool app's alone: the app's code only says when something went well or wrong, and where the banner and the Settings row go, never when or whom to ask.

You need the developer's **taool key**, which looks like `taool_public_` followed by 31 letters and digits (never the server key, `taool_secret_…`, which belongs only on a server). It's usually in the prompt that sent you here. If not, ask for it: it's on the taool app's TaoolKit page. The key is public, so hard-coding it in the app is correct.

**Ask the developer which moments are good ones**, if the prompt that sent you doesn't say: the user just finished something, reached a milestone, saved their work, came back for the tenth time. Never at launch, in the middle of a task, or right after a purchase.

## 1. Add the package

- **Xcode project:** add a package dependency on `https://github.com/taoolcom/taool-swift` (Up to Next Major Version from 1.0.0), with the `TaoolRatings` product linked to the app target, and to any other app target that ships to the App Store (a separate Mac app). Never to widgets or extensions.
- **SwiftPM:** `.package(url: "https://github.com/taoolcom/taool-swift", from: "1.0.0")` and `.product(name: "TaoolRatings", package: "taool-swift")`.
- **The project has the package already** (for another TaoolKit product): only link `TaoolRatings`, never add the package again.

It needs iOS 17, iPadOS 17, macOS 14 or visionOS 1, where the App Store has a rating prompt; it doesn't build for watchOS or tvOS. If the app supports older versions, stop and tell the developer.

## 2. Apply the modifier at the root of every scene

Find the `App` struct (`@main`), and put the modifier on the root view inside each `WindowGroup`, outside any switch between signed-out and signed-in UI:

```swift
import SwiftUI
import TaoolRatings

@main
struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .taoolRatings(key: "taool_public_REPLACE_ME")
        }
    }
}
```

- **Debug builds with their own bundle ID:** pass the App Store app's, `bundleID: "com.example.app"`.
- **The banner's place:** at the top of the screen to start with, the app's content moving down for it. If the app has a home screen with a scroll view, ask the developer whether it should sit at its top instead, scrolling with it: then pass `banner: .inline` and put `TaoolRatings.Banner()` there (step 4). The developer picks the prompt or the banner in the taool app; the code never does.
- **Only if the developer asks for TaoolRatings to send nothing about its users:** `analytics: .off`. Prompts still follow the rules, but taool can't count them, an audience's milestones never match, and the banner's answer holds on that device alone.
- **The app asks for ratings already** (`requestReview`, `SKStoreReviewController`): remove those calls, so the two never ask twice.

## 3. Record the good moments

```swift
TaoolRatings.record("workout-finished")
```

- Call it every time the moment happens: the rules decide whether it asks. It's safe from any thread and never waits.
- Name moments like `workout-finished`: letters, digits, `.`, `_` and `-`, up to 64. Each name shows in the taool app, where the developer picks which ones ask; until they do, every moment does. Record more good moments rather than fewer: one that isn't picked never asks, and can be picked later with no app update.
- A moment is *when* to ask. *Who* is asked (has reached onboarding, finished ten workouts) is the audience in the taool app, from TaoolMilestones' milestones: never put a condition of your own around `record`.
- When something goes wrong for the user (a failed sync, an error alert, a purchase that didn't go through), call `TaoolRatings.recordError()`: no prompt for the rest of the session, nor for a day.

## 4. A Rate row in Settings

Ask the developer whether the app has a Settings or About screen, and put a `ReviewLink` there: it opens the App Store's page for writing a review of the app. It's always there and never asks by itself, so it's where users who want to rate go looking, and asking stays with the rules.

```swift
Section {
    ReviewLink()   // "Rate on the App Store", in the app's language (or the one locked in taool)
    ReviewLink { title in Label(title, systemImage: "star") }   // those words in the app's own look, as its other rows
    ReviewLink { Label("Rate MyApp", systemImage: "star") }   // or the app's own label, from its own string catalog
}
```

With `banner: .inline` (step 2), put the banner at the top of the home screen's scroll view; it shows nothing until a moment asks with it, and is as wide as it's given:

```swift
ScrollView {
    TaoolRatings.Banner()
    …
}
```

Or in the app's own design, TaoolKit still deciding when it shows, opening the App Store and remembering the answer:

```swift
TaoolRatings.Banner { ask in
    MyCard {
        Text(ask.title)                         // "Enjoying MyApp?"
        Text(ask.message)
        Button(ask.button, action: ask.rate)    // "Rate": the App Store's page for writing a review
        Button("Not Now", action: ask.dismiss)
    }
}
```

## 5. Check it

1. Build the app.
2. Nothing asks until the developer turns Ask for Ratings on for the app in the taool app (its TaoolKit page → Rating Prompts): say so.
3. In a debug build, the prompt or the banner shows whenever an ask is due (the App Store's prompt without sending a rating), and the days and sessions don't apply, so the first good moment on a fresh install asks; then once a version, as everywhere. To ask again, call `TaoolRatings.reset()` (DEBUG builds only), or delete the app. TestFlight never shows the App Store's prompt.

## How it decides

An ask goes when every one of these holds: the device has heard the rules from taool and the developer turned them on; the moment is one the rules pick (every moment, until the developer picks); the user is in the rules' audience (everyone, until the developer sets one); the banner hasn't been answered, Rate or its close button, on any of this Apple Account's devices; no newer version is out (with TaoolUpdates in the app), and the app's ratings aren't dropping since this version; the app was first downloaded (or first ran with TaoolRatings, where StoreKit can't say) at least the rules' days ago, never under a day; the device has had at least the rules' sessions, never under 2 (a launch, or coming back after half an hour away); it hasn't asked in this version, and enough versions have run since the last ask; it has asked fewer than 3 times in 365 days, Apple's own limit for its prompt, which the banner keeps too; no error in this session or the last day; a scene with the modifier is active; and TaoolKit's update screen, What's New page, a message's sheet or another of its banners isn't up. Apple then decides whether its prompt shows; the banner shows once it's on a screen, and lasts the session.

## Privacy

Tell the developer what TaoolRatings sends: it asks taool for the app's rules (with the key and bundle ID, nothing about the user) and checks in through TaoolAnalytics, which it includes, adding each ask (its moment and when), the moments' names, the banner's answer and the Settings row's taps; the banner's answer is kept with the Apple Account so it never asks again on its other devices. What an audience reads about the device (its country, purchases) stays on it. Its privacy manifest declares product interaction, for analytics and app functionality, not linked to the user and not used for tracking, alongside TaoolAnalytics' own; the App Store privacy answers should include it.

## Rules

- Don't put the prompt behind a question of your own ("Enjoying the app?"), offer anything for a rating, or call `requestReview` yourself: Apple's guidelines forbid the first two, and the third skips the rules. An audience goes by what users did (paid, stayed, reached a milestone), never by asking how they feel first.
- The banner is a review request of the app's own, which App Review's guideline 5.6.1 asks apps to make with Apple's prompt; whether to use it is the developer's call in the taool app, never the code's. `ReviewLink`, which the user taps by choice, asks nothing.
- Don't call it from widgets, extensions or App Clips.
- The key is the same for all of the developer's apps. TaoolKit finds the app from its bundle ID.
