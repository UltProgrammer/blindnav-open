# BlindNav Open

Simulation-first Flutter companion for assistive smart glasses and data acquisition. The app includes a high-contrast voice-first user view, guide dashboard, OpenStreetMap map, many-to-many assignment filtering, message/command controls, SQLite event logging, and JSON/CSV serialization.

## Run the simulation

From this folder, run `flutter pub get`. If the Android platform folder is missing, run `flutter create --platforms=android .`, then `flutter run`.

The first screen has separate Guide and Visually impaired sign-in and registration flows. Demo credentials:

| Account spoken | Voice PIN |
| --- | --- |
| Amina | two four six eight |
| Youssef | one three five seven nine |
| Nour guide | account `nour`, password `NourDemo1!` |
| Samir guide | account `samir`, password `SamirDemo1!` |

Guide registration requires an 8+ character password with a number, uppercase letter, lowercase letter and special character. Visually impaired registration uses a 4–6 digit PIN and requires one primary guide; additional guides are optional secondary assignments. Assignments are saved locally and each guide view shows only people linked to that guide. New local account credentials are salted and hashed, with account records kept in secure storage. Authentication remains simulation-only until a backend adapter is configured. The 7-day timestamp uses flutter_secure_storage.

## Architecture

- lib/models.dart: user roles, detected objects, telemetry and messages.
- lib/services/session_service.dart: UTC 168-hour session validity and PIN digit normalization.
- lib/services/assignment_service.dart: relationship filtering used by the guide view.
- lib/services/mock_backend.dart: offline demo users, links and sample telemetry.
- lib/services/daq_service.dart: SQLite event store, JSON/CSV serialization and urgent-first message queue.
- lib/services/telemetry_service.dart: JSON parsing and nearest-valid sensor fusion.
- lib/screens: voice login and role-specific user interfaces.

## Backend connection (self-hosted Supabase)

Supabase Community Edition can be self-hosted with Docker. Keep the database private, use TLS at the reverse proxy, disable public signup unless intended, and configure backups and updates. Create these tables (UUIDs assumed):

    create type app_role as enum ('visually_impaired', 'guide');
    create table profiles (
      id uuid primary key references auth.users(id) on delete cascade,
      display_name text not null, role app_role not null, created_at timestamptz not null default now()
    );
    create table assignments (
      user_id uuid not null references profiles(id) on delete cascade,
      guide_id uuid not null references profiles(id) on delete cascade,
      created_at timestamptz not null default now(), primary key (user_id, guide_id)
    );
    create table telemetry (
      id bigint generated always as identity primary key,
      user_id uuid not null references profiles(id) on delete cascade,
      recorded_at timestamptz not null, lat double precision, lon double precision,
      nearest_cm real, objects jsonb not null default '[]', imu jsonb,
      shout boolean not null default false, fall_stage smallint, sos boolean not null default false,
      device_id text
    );
    create table messages (
      id uuid primary key default gen_random_uuid(),
      user_id uuid not null references profiles(id) on delete cascade,
      guide_id uuid not null references profiles(id) on delete cascade,
      sender_id uuid not null references profiles(id),
      kind text not null check (kind in ('text','voice','command','event')),
      body text, media_path text,
      command text check (command is null or command in ('CANCEL','SOS','LOC','STATUS')),
      created_at timestamptz not null default now()
    );
    create table daq_sessions (
      id uuid primary key default gen_random_uuid(),
      user_id uuid not null references profiles(id) on delete cascade,
      started_at timestamptz not null default now(), stopped_at timestamptz
    );

Enable row-level security on every table. Profile SELECT should permit the authenticated user’s own row, or a visually impaired profile only where an assignment links its ID to auth.uid(). Assignment SELECT should require user_id = auth.uid() or guide_id = auth.uid(). Telemetry SELECT should require user_id = auth.uid() or an assignment joining the telemetry user_id to auth.uid(). Message SELECT should require user_id = auth.uid() or guide_id = auth.uid(). For writes, require sender_id = auth.uid() and an assignment for the message’s user/guide pair. Permit only administrators to create assignments or change roles. Validate commands server-side against CANCEL, SOS, LOC, STATUS. Derive role from the profiles row, never client input.

Replace MockBackend with an adapter using Supabase REST/realtime and Auth API (or PocketBase). Apply server policies before adding realtime subscriptions. Secure refresh credentials using flutter_secure_storage; do not persist raw PINs. A 7-day local shortcut must revalidate the refresh credential with the server. Production voice PIN auth needs a server verifier with rate limiting and lockout. This demo checks only in-memory demo accounts. Never put the Supabase service-role key in the app. Use TLS, short-lived user JWTs, protected voice media storage, and audit access to location and SOS data.

## Telemetry and hardware integration

Example payload:

    {"lat":30.0444,"lon":31.2357,"nearest_cm":74,"objects":[{"label":"Person","distance_cm":74,"direction":"ahead","confidence":0.94}],"fall":false,"shout":false,"sos":false,"battery":86}

An ESP32 gateway should publish authenticated HTTPS or MQTT over TLS. Include device ID, monotonic sequence, UTC time, and sensor calibration/version. Fuse HC-SR04 and Sharp GP2Y0A21YK0F measurements using the nearest valid calibrated reading; clamp/scale at the application layer, and transmit sensor quality. Encode object bearing in degrees or a documented direction vocabulary.

The fall pipeline belongs on the device/gateway: free-fall below 0.3 g for over 100 ms, impact above 2.5 g within 500 ms, tilt above 60 degrees, then inactivity near 1 g for 3 s. Emit a staged event and keep a 20-second local cancel window; allow explicit CANCEL. Calibrate MAX4466 shout threshold, GPS/GPRMC decoding, and sensor parameters per device. This app does not connect to ESP32 or implement the sensor state machine yet. Person, Curb and Bicycle in `MockBackend.sample` are fixed sample labels; their distances are demonstration values, not measurements from a phone or glasses camera. Live distances need calibrated ranging sensors and a gateway. A physical glasses button and camera are not connected yet.

## Remote commands and text reading

Guide remote commands are checked against person-guide assignments. `LOC` asks the wearer whether to share location; it does not transmit automatically. `STATUS` speaks the sample battery state to the wearer. `CANCEL` asks the wearer app to clear an active alert. The wearer initiates SOS. Requests and responses remain in local simulation.

The visually impaired screen can photograph printed text with the phone camera, recognize Latin-script text on-device with ML Kit, and read it aloud with Flutter TTS. This uses `image_picker` and `google_mlkit_text_recognition`, which support Android/iOS mobile builds, not web/desktop. The current iOS ML Kit package requires iOS 15+ and its Latin OCR resource bundle setup; non-Latin recognition needs additional platform resources. Phone-camera OCR is separate from the glasses camera and button, which still need hardware integration.

## DAQ and status

DaqService records UTC timestamped events in local SQLite and provides exportCsv() and exportJson(). Call log(kind, payload) for sensor samples, messages and alert events. The guide view includes session controls. A production adapter needs a retryable outbox, conflict handling, and retention/deletion controls before telemetry sync. Map tiles use OpenStreetMap; follow its tile usage policy or self-host tiles for high volume.

This is a runnable starting codebase, not a safety-certified navigation or emergency service. Demo accounts, fixed sample positions, sample object detection and simulated messaging are clearly isolated in MockBackend. Backend auth/realtime, actual voice recording/playback, remote transport, glasses button/camera/sensor integration, map trail, sensor alarms and export file sharing need integration before real-world use. Do not rely on the demo to summon help or avoid hazards.
