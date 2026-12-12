# Client Lookup (native iOS)

Native SwiftUI app: address → residents open in real Safari (you pass any human check and find the client there) → enter/paste name and confirmed contact → app fills SCE "Lookup by Account Holder". The app never reads the TruePeopleSearch page and **never presses Continue**.

## Privacy
- SCE web data is kept **in memory only** and wiped when you tap **Done**.
- No analytics, no servers of its own. It only loads truepeoplesearch.com and sce.com.
- Client details are kept only in memory and are cleared on **Done** or **Start over**.

## Build (from Windows)
1. Put this folder in a **private** GitHub repo.
2. Edit `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml` to match your provisioning profile.
3. Push to the `main` branch, or go to **Actions → Build unsigned IPA → Run workflow**.
4. Download the `ClientLookup-unsigned-ipa` artifact and sign/install it with your usual tool and dev certificate.

On a Mac, you can instead run `brew install xcodegen && xcodegen generate`, then open `ClientLookup.xcodeproj`.

## Start it from your Shortcut
Replace the Scriptable "Run Script" action with these two actions:
1. **URL Encode** your "CLIENT LOOKUP …" text (or a TruePeopleSearch link).
2. **Open URLs**: `clientlookup://run?input=` followed by the encoded text.

If you open the app with no input, use **Use my location**, type the address, or tap **Paste TruePeopleSearch link**.

## Fixing the page logic
All page reading/filling is JavaScript in `ClientLookup/Probes.swift`, the same code as the Scriptable script. If SCE changes its form, tap **Copy form info** and send the output to Claude.
