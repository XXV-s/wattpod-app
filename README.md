# WattPod app and backend

A Flutter app (Android, iOS, web) and a Supabase backend for the WattPod energy monitor, built from
`WattPod_App_Backend_PRD.md`.

| Folder | What it holds |
|---|---|
| `app/` | The Flutter app. Every screen talks to `WattPodRepository`, which is either the live backend or Demo Mode |
| `supabase/` | Database migrations, edge functions, database tests |
| `tools/` | A simulated pod, and the checks |

## See it in five minutes (Demo Mode, no backend)

1. Install [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or later, and Chrome.
2. Run:

   ```powershell
   cd app
   flutter pub get
   flutter run -d chrome
   ```

3. Tap **Open the demo**, tick the consent box, and continue.

In **Settings > Viva demo** you can trigger the 60-second warning, change the projected usage, switch between the
three model modes, and simulate drift, a failed switch-off or a sensor fault. Everything in Demo Mode is simulated
and is labelled DEMO.

## Run it with the local backend

You also need [Node](https://nodejs.org) 20 or later and [Docker Desktop](https://www.docker.com/products/docker-desktop/),
running.

```powershell
npm install
npx supabase start          # the first run downloads several GB
npm run config              # writes app/local.env.json with the local address and public key
npm run household           # makes a test login with a paired pod, saved in .device.json
npm run pod                 # the simulated pod, posting once a second. Leave it running
```

In a second terminal:

```powershell
cd app
flutter run -d chrome --dart-define-from-file=local.env.json
```

Sign in with the email and password from `.device.json`. `npx supabase stop` shuts the backend down and keeps its data.

`local.env.json` and `.device.json` are git-ignored. Do not commit them.

### On an Android phone

`127.0.0.1` on a phone means the phone itself. In `local.env.json`, use your PC's Wi-Fi address instead, such as
`http://192.168.1.20:54321`. Android blocks plain `http` in release builds, so use a debug build (`flutter run`) for
this, or deploy to Supabase and use its `https` address.

To build the app: `flutter build apk --dart-define-from-file=local.env.json`. The release build is signed with the debug
key. Make your own signing key before giving it to anyone outside the team.

## Checks

| Command | Covers | Needs |
|---|---|---|
| `cd app; flutter analyze; flutter test` | Tariff reference bills, ToU boundaries, projection, sign-out | Flutter |
| `npm run check:demo` | Demo Mode with the network blocked | A web build |
| `npm run check:responsive` | Widths from 320 to 1440 px, headings, keyboard use and focus rings | A web build |
| `npm run screenshots` | Every screen at both sizes, saved in `shots/` for a person to look at | A web build |
| `npm run test:db` | Row-level security, rollup and retention jobs | Backend |
| `npm run check:contract` | What the pod functions accept and refuse | Backend |
| `npm run check:isolation` | One user cannot reach another's data, and the test notices when a policy is missing | Backend |
| `npm run check:live` | App, backend and simulated pod together, including export and account deletion | Backend, web build |
| `npm run check:latency` | 100 toggles over 10 minutes. Run it with nothing else busy | Backend, web build |

The web build for these is:

```powershell
cd app
flutter build web --no-web-resources-cdn --dart-define-from-file=local.env.json
```

`--no-web-resources-cdn` keeps Flutter's own files on your server. Without it the page fetches them from Google, which
breaks offline use and the "no third parties" statement in the privacy notice.

**Simulator timings are not hardware timings.** Quote them in the report only as simulator results.

## Connect the real ESP32

1. In the app, sign in, enter the pod's code (capitals, digits and dashes, such as `WATTPOD-G10-001`) and copy the key.
   It is shown once, and the database keeps only a hash of it. If it is lost, use **Settings > Replace pod key**.
2. Put the code, the key and the project address in the firmware's private settings file, not in the sketch itself.
3. Once a second, `POST` to `<address>/functions/v1/ingest-telemetry` with the headers `Content-Type: application/json`
   and `x-device-key: <key>`, and the PRD section 5 body. Any field not in the contract is refused.
4. The reply holds `commands`, `geofence_status` and `rules`. Carry out each command once, and remember its `id`, because
   it is sent again until it is acknowledged. A command not acknowledged within 10 seconds is dropped.
5. `POST` the result to `<address>/functions/v1/ack-command`:
   `{"device_code": "...", "command_id": "...", "status": "VERIFIED", "load_w": 2}`. Use `VERIFIED` when the load has
   dropped below 20 W, `FAILED` when it has not, and `ACKED` for commands with nothing to verify. The server checks
   `load_w` itself: `VERIFIED` at 20 W or more is recorded as a failure.
6. If an upload fails, carry on with the next one. `kwh` is a running total, so a missed second loses no energy.

`tools/device_sim.mjs` does all of this in about 100 lines and is the reference to copy.

### What the team must change on the pod

- **Wire a second relay input for Branch 2.** The build guide wires only IN1 to GPIO6. The PRD wants a Water Heater switch
  on Branch 2, so a second input and a free GPIO are needed. It switches the whole kitchen circuit, not only the heater.
  Mains work belongs to the competent person on the bench rig.
- **Read `payload.branch`** on `RELAY_ON` and `RELAY_OFF`. It is always `b2`; refuse anything else.
- **After a failed switch-off,** send `FAULT_SAFE_STATE` until `RESET_RELAY` arrives, and acknowledge the command as
  `FAILED`. The server uses that and the power readings to work out which load to show as faulty.
- **Send `relay_b2_on`** (true or false) with each reading. Until then the app judges Branch 2 by its power.
- **Switch the air-conditioner by infrared** (`IR_AC_ON`, `IR_AC_OFF`), never through the hobby relay.

## Put it on Supabase

1. Create a project in **Southeast Asia (Singapore), `ap-southeast-1`**. The privacy notice promises this region.
2. Run:

   ```powershell
   npx supabase login
   npx supabase link --project-ref <your-project-ref>
   npx supabase db push
   npx supabase functions deploy
   ```

3. Copy the project address and its **publishable** key into a file like `local.env.json`, and build the app with it.
   Never put the secret or service-role key in the app or the firmware.
4. Supabase asks new users to confirm their email by default. The app tells them to.

One reading a second is about 2.6 million function calls a month for each pod. Check that against your plan's limits
before leaving a pod running.

## Known limits

- The in-app warning needs the app to be open. When it is closed, the pod's buzzer and button are the warning. Phone
  notifications would need a push service, which the PRD does not include.
- In a browser, Home and Away are set by hand. The phone app uses your location.
- The local function server sometimes restarts a worker and drops a reading or two. The pod carries on with the next one.

Not tested yet, because it needs equipment this was not built on:

- The Android build, which needs the Android SDK licences accepted (`flutter doctor --android-licenses`).
- iOS, which needs a Mac.
- Home and Away detection on a real phone with the app closed.
- Everything on the real pod: switching time, a 24-hour run, a packet capture showing that no waveform leaves the pod,
  and the five-person usability test.
