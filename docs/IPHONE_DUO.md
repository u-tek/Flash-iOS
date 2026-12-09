# Flash-MoE on iPhone Duo — no Mac, no Xcode

This fork builds the Flash-MoE iOS app entirely on GitHub Actions macOS runners,
signs it with an App Store Connect API key, and ships it through TestFlight.
The app downloads the model itself over Wi-Fi and streams the MoE experts from
the phone's SSD.

## One-time setup (manual, ~15 minutes, any browser)

Bundle id used everywhere: **`io.github.utek.flashmoe`**
(to change it, set the repository variable `APP_BUNDLE_ID` and `APP_BUNDLE_ID` in `FlashMoE-iOS/project.yml`).

1. **App ID with the memory capabilities** — developer.apple.com → Certificates, IDs & Profiles →
   Identifiers → **+** → App IDs → App → Description `Flash-MoE`, Bundle ID *Explicit*
   `io.github.utek.flashmoe`. Under Capabilities tick **Increased Memory Limit** and
   **Extended Virtual Address Space** (also *Increased Debugging Memory Limit* if listed).
   Register.
2. **App record** — appstoreconnect.apple.com → Apps → **+** → New App → iOS, any unique
   name (e.g. "Flash-MoE Duo Lab"), language, the bundle id above, SKU `flashmoe`.
   (Apple's API cannot create app records.)
3. **API key** — App Store Connect → Users and Access → Integrations → App Store Connect API →
   **Team Keys** → generate a key with **Admin** access (needed for cloud-managed signing).
   Download the `.p8` (only possible once) and note the *Key ID* and *Issuer ID*.
4. **GitHub secrets** — this repo → Settings → Secrets and variables → Actions → New repository secret:
   - `ASC_KEY_ID` — Key ID
   - `ASC_ISSUER_ID` — Issuer ID
   - `ASC_KEY_P8` — the full text of the `.p8` file (open it in Notepad, copy everything)
   - `APPLE_TEAM_ID` — developer.apple.com → Account → Membership details → Team ID
5. **Actions** — this repo → Actions tab → enable workflows (forks start with them disabled).
6. **iPhone** — install **TestFlight** from the App Store, signed in with the same Apple ID
   as the developer account.

## Builds

| What | How | Cost |
|---|---|---|
| Compile check | every push | free (public repo) |
| TestFlight build | push tag `tf-<n>` or run *iOS release* manually | free (public repo) |
| Ad hoc IPA (fallback) | push tag `adhoc-<n>`; needs secret `DEVICE_UDID` | free (public repo) |

The release job **fails before uploading** if `increased-memory-limit` or
`extended-virtual-addressing` is missing from the signed app or its provisioning
profile; the job summary shows a table of both.

## On the phone

1. Open TestFlight → Flash-MoE → Install.
2. In the app: *Download from HuggingFace* → **Qwen 3.5 35B-A3B Tiered** (13.4 GB) or
   4-bit (19.5 GB). Wi-Fi only by default; resumes after interruptions and restarts.
3. Tap the model to load it, then the **stethoscope** button → Diagnostics →
   **Run benchmark** → **Copy report**, and paste the report back.

The report contains: memory limit actually granted (`os_proc_available_memory` +
footprint), the entitlements read back from the installed binary's own code
signature, reservable address space, benchmark tok/s with a sample of the
output, download state, errors, and the log tail of this run and of the previous
run (useful after an out-of-memory kill).

## Fallback: ad hoc install from Windows

If TestFlight builds don't get the higher memory limit:
1. Find the iPhone's UDID (Apple Devices app for Windows → device → click the serial number).
2. Add it as repository secret `DEVICE_UDID`.
3. Push a tag `adhoc-1` (or `adhoc-dm-1` to also request the development-only
   `increased-debugging-memory-limit`). Download the IPA artifact from the run.
4. Install it with a Windows tool that installs pre-signed IPAs (for example 3uTools or
   iMazing). Developer Mode may need to be enabled on the phone.
