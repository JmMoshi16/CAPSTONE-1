# ECOReward: mobile app

The Flutter app where customers scan the bin's QR codes, earn points, unlock badges and redeem Crave café treats, and where staff with an admin account run the reward programme.

## The ECOReward system

ECOReward Bin rewards café customers for sorting their waste. The system has three projects, and all of them
share one Firebase project, `ecoreward-bin` (Authentication and Cloud Firestore):

| Project | Repository | Built with | Who uses it |
|---|---|---|---|
| **Kiosk** (the smart bin) | [App.py---CASPTONE](https://github.com/JmMoshi16/App.py---CASPTONE) | Python 3.11, YOLOv8, OpenCV, ESP32 | Customers at the bin |
| **Mobile app** | [CAPSTONE-1](https://github.com/JmMoshi16/CAPSTONE-1) | Flutter (Android, iOS) | Customers, plus staff with an admin account |
| **Admin website** | [CAPSTONE-1-WEB](https://github.com/JmMoshi16/CAPSTONE-1-WEB), live at capstone-2-web.vercel.app | Next.js 14, Tailwind | Café staff at the counter |

The projects never call each other directly. Each one reads and writes Firestore, and the Firestore security
rules decide what each one may do.

```mermaid
flowchart LR
  K["Kiosk PC<br/>app.py + camera + ESP32 sorter"] -- "creates qr_tokens, detections,<br/>kiosk heartbeat, bin fill levels" --> F[("Firebase<br/>Auth + Firestore")]
  A["Mobile app<br/>Flutter"] -- "claims tokens, credits points,<br/>redeems rewards" --> F
  W["Admin website<br/>Next.js"] -- "manages rewards, hands out codes,<br/>Manual Claim" --> F
  K -. "QR code on screen" .-> A
  A -. "reward code shown at the counter" .-> W
```

### A customer's journey

1. **Deposit.** The customer drops one item onto the kiosk tray. The camera and the YOLO model identify it, the
   scale weighs it, and the ESP32 tips it into the right bin (Biodegradable, Recyclable or Residual).
2. **QR code.** Only after the ESP32 confirms the drop does the kiosk save a one-time token to `qr_tokens`. It
   then shows the QR code `ECOBIN:<wasteType>:<token>`, valid for 20 minutes.
3. **Earn.** The customer scans the QR code with the app. The app claims the token and credits points, with a
   streak bonus and any badge bonus. It writes `waste_logs` and `qr_scan_history`. The kiosk sees the claim and
   shows "Claimed!".
4. **No phone?** The kiosk shows a claim code (`ECO-1234`) instead. Staff enter it on the website's **Manual
   Claim** page with the customer's username, and the customer is credited exactly like a phone scan.
5. **Redeem.** In the app the customer redeems a Crave menu item. The points are taken off and an 8-character
   code is created, valid for 7 days.
6. **Hand out.** At the counter, staff type the code on the website (**Rewards & Redemptions → Redemptions**). The
   site says whether it is valid, already handed out, expired or unknown. Staff click **Mark as Claimed**, and the
   customer's app shows "Handed out" within a second.

### Firestore collections

| Collection | Written by | Read by |
|---|---|---|
| `users` | app (sign-up, scan, redeem); website Manual Claim | the owner; admins |
| `profiles` | app and website, always an exact copy of the public fields of `users` | every signed-in user (leaderboard) |
| `qr_tokens` | kiosk (creates); app (claims); website Manual Claim; staff in the app (manual QR) | app, kiosk, website |
| `waste_logs` | app (each scan); website Manual Claim | the owner; admins |
| `qr_scan_history` | app (each scan) | admins (website Scan History) |
| `rewards` | admins (website and app); a redeem lowers `stock` by 1 | everyone signed in |
| `redemptions` | app (redeem); admins mark them `claimed` | the owner; admins |
| `detections` | kiosk (one per issued code, with the model file and its SHA-256) | admins, in the Firebase console |
| `kiosks`, `bins` | kiosk (heartbeat, fill levels) | admins (website Bin Management) |

### Shared business rules

Each project keeps a copy of the same `rules.json`: the kiosk in `config/rules.json`, the app in
`assets/config/rules.json`, the website in `config/rules.json`. The kiosk's `ConfigParityTest` fails if the copies
disagree, so change all three together.

| Rule | Value |
|---|---|
| Points per item | Biodegradable 15 · Recyclable 10 · Residual 5 |
| Streak multiplier (days in a row with a scan) | 1–2 days ×1 · 3–6 days ×1.5 · 7+ days ×2 |
| Compact bonus | +5 for a crushed can, bottle or cup, added after the streak multiplier. The kiosk judges it by how small the item looks on the tray (`compactBonus` in `rules.json`) and writes it on the token as `bonusPoints` |
| QR code validity / reward code validity | 20 minutes / 7 days |
| Ranks (lifetime points) | Bronze 0 · Silver 50 · Gold 200 · Platinum 500 |
| Levels (lifetime points) | Seedling 0 · Sprout 100 · Grower 250 · Warrior 500 · Champion 1000 · Legend 2000 |
| Badges (one-time bonus when unlocked) | First Scan +5 · 5 Scans +10 · Eco Starter (10 scans) +15 · Eco Warrior (25) +20 · Eco Champion (50) +25 · Point Earner (50 pts) +5 · Century Club (100 pts) +10 · Platinum Eco (500 pts) +20 · On a Roll (3-day streak) +10 · Week Warrior (7-day streak) +20 |

Spending points lowers the balance only. Rank, level and the leaderboard use **lifetime** points, so redeeming
never demotes anyone.

### Security in one paragraph

All access goes through the Firestore rules in the kiosk repository (`firebase/firestore.rules`, 101 emulator
tests). They stop customers from making themselves admin, reading other customers' e-mails, adding more than +100
points in one write, claiming a QR code twice, or creating a reward code without paying for it. Admins are
accounts whose `users/{uid}.role` is `admin` (or that have the `admin` custom claim). The kiosk uses its own
limited identity (`kiosk: true`). **Known limit:** the phone credits points itself, so the rules can only bound
each write. The real fix is a Cloud Function that credits points on the server (Blaze plan).
**Status:** the rules in the repository are **not deployed yet**. Deploy steps are in the kiosk README.

---

## This project: the mobile app

One Flutter app serves two kinds of user. After sign-in, `main.dart` opens the **customer** home, or the **staff
console** when `users/{uid}.role` is `admin`. The app talks to Firestore directly through
`lib/services/firebase_service.dart`, and every write it makes is one the rules in the kiosk repository allow.

### What customers can do

- **Scan** a kiosk QR code (`mobile_scanner`). This claims the token once, credits points, applies the streak
  multiplier and any newly unlocked badge's bonus, and writes `waste_logs` and `qr_scan_history`. All of it happens
  in one transaction (`claimScan`), so a QR code can never pay twice.
- **Home:**
  - the balance, rank and level;
  - the next affordable treat, as a Crave menu card with the drink "filling up" (`RewardFill`);
  - streak and weekly goal;
  - the bell, whose number counts new reward codes and clears once opened.
- **Rewards:**
  - the Crave menu by category;
  - press and hold to redeem;
  - **My codes**, which follows the counter live (`watchUserRedemptions`): a code staff hand out turns
    **Claimed** at once;
  - a full-screen, high-contrast code for the counter that switches to **Handed out**.
- **Activity** (scan history and impact charts), **Leaderboard** (public `profiles`, by lifetime points),
  **Badges** (progress and the bonus each pays), **Profile** (photo, username, appearance, notifications, privacy,
  sign out).
- **Local notifications** for points credited and badges unlocked. Permission is asked after the first scan,
  with an explanation first.

### What staff can do (admin accounts)

- **Dashboard:** today's scans, points, waiting codes and bin status.
- **Users:** customers ranked by lifetime points, with their history.
- **Rewards:**
  - add, edit and hide rewards;
  - **import the Crave menu** in one tap (`lib/core/crave_menu.dart`);
  - hand out codes.
- **Manual QR:** create a token and print a PDF receipt (`printing`, `pdf`).

The admin website covers the same counter work on a computer.

### Reward photos

Photos ship inside the app (`assets/rewards/*.webp`, 30 Crave menu items). A reward gets a photo when its title
contains a known word: "matcha" → Matcha Dream, "caramel" → Caramel Drip, "burger" → OG Burger, and so on. The
list, and its order, is in `rewardPhoto()` in `lib/widgets/ui/marks.dart`. A new item with a new photo needs the
image in `assets/rewards/`, one line in that list, and a new app build. Without a match the app shows a plain icon.

### Folder map

```
lib/main.dart                 start-up, Firebase, routing by role
lib/core/                     rules and tokens: gamification.dart (streak, multiplier, credit cap) · tokens.dart (colours,
                              type, spacing) · app_theme.dart / admin_theme.dart · crave_menu.dart · dates.dart
lib/models/models.dart        UserModel, WasteLog, Reward, Redemption, … (fromDoc / toMap)
lib/services/                 firebase_service.dart (all Firestore access) · notification_service.dart · sound · appearance
lib/screens/customer/         home, rewards, scanner, activity, leaderboard, badges, profile, sheets
lib/screens/admin/            staff dashboard, users, rewards, QR + PDF receipt
lib/widgets/ui/               component library: buttons, sheets, cards, floating nav, coin, reward photos, motion
assets/                       brand/ (Crave logo) · rewards/ (menu photos) · config/rules.json · fonts
test/                         unit, widget, layout, large-text, contrast and golden tests
```

### Design system

- **Colours:** Crave's navy `#142477`, yellow `#FFC914` and cream `#FFF8EC`. The customer app follows the system
  light or dark setting. The staff console is always dark.
- **Type:** Fraunces for display and DM Sans for text. Nothing is smaller than 11 sp.
- **Tokens:** all values live in `lib/core/tokens.dart`. Screens import `lib/widgets/ui.dart`, never raw colours.
- **Large text:** layouts are tested up to 2× text. The bottom-bar names grow only up to 1.15× so five names fit.
- **Motion:** entrance animations play once per session and respect "reduce motion".
- **Accessibility:** touch targets are at least 48 dp, and contrast is checked by `test/contrast_test.dart`.

### Set up, run, build

1. Install Flutter 3.47 and Android Studio (for its JDK and the Android SDK).
2. Firebase config is already in the repository:
   - Android: `android/app/google-services.json`;
   - iOS: `lib/firebase_ios_options.dart`.

   These are public client keys; the security rules protect the data.
3. Run and build:
   ```bash
   flutter pub get
   flutter run                                                       # on a connected phone
   flutter build apk --release --target-platform android-arm64       # → build/app/outputs/flutter-apk/app-release.apk
   adb install -r build/app/outputs/flutter-apk/app-release.apk
   ```
4. **iOS:** GitHub Actions (`.github/workflows/ios-ipa.yml`) builds an unsigned IPA for sideloading.

### Tests

```bash
flutter analyze                                    # must print "No issues found!"
flutter test                                       # 921 tests
flutter test --tags golden --run-skipped           # 7 screenshot (golden) tests; --update-goldens to re-record
```
They cover:
- **Rules and credits:** points, streaks, badges and their bonus, the +100 credit cap, the redeem writes the rules
  require, and parity with `rules.json`.
- **Behaviour:** live codes, the bell, the greeting clock, scanner permissions, flows.
- **Layout:** every main screen at several phone sizes and text sizes, in light and dark.

`.github/workflows/ci.yml` runs analyze and test on every push.

### Before a store release

- The package and bundle ids are still `com.example.ecoreward_bin` / `com.example.ecorewardBin`. Changing them
  means registering the app again in Firebase.
- Release builds are signed with the debug key until `android/key.properties` and an upload keystore exist.
- **Store requirements:** in-app account deletion, a public privacy-policy URL, and the café's written permission
  for the Crave logo and photos.
- The notification icon should be a single-colour icon.

For sideloading and the capstone demo, none of these block.
