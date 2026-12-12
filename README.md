# Elyra Vita

Elyra Vita is a SwiftUI-based iOS health and lifestyle app focused on making everyday wellbeing easier to understand and manage.

This repository contains the current learning and development version of the project. It is being built step by step to explore modern SwiftUI architecture, SwiftData persistence, reusable components, and a clean feature-based project structure.

## Current status

Elyra Vita is a working app for everyday health tracking. Data is stored locally on the device with SwiftData (no iCloud).

- **Today:** calories and macros, water, habits and weight at a glance, with customisable cards
- **Food:** meals by type, food search and barcode scanning, custom foods and favourites; own recipes and imports from websites, recipe books, nutrition per serving, cooking mode with timers
- **Planning:** habits with reminders, streaks and optional check-off from Apple Health, shopping lists sorted by supermarket department with staple items, to-do lists
- **Analysis:** weekly review, trends and logbooks for water, weight, calories and activity
- **Apple Watch:** water, weight, habits and lists, plus complications
- Selectable accent colour (turquoise by default), light and dark appearance, German interface

Synchronisation through Supabase (Sign in with Apple, households, shared shopping and to-do lists) is built but only enabled in debug builds. The server side for adding items to a shopping list from Home Assistant is described in [docs/home-assistant.md](docs/home-assistant.md).

## Technology

- Swift, SwiftUI, SwiftData
- HealthKit (reads activity and body values, writes water and weight)
- WatchConnectivity and WidgetKit on Apple Watch
- Supabase (Postgres with row level security)
- iOS 26.0+, watchOS 11.0+
- Bundeslebensmittelschlüssel (BLS) 4.0 and Open Food Facts (food data)

## Data sources

The built-in basic foods come from the German nutrient database (BLS):

> Max Rubner-Institut (2025): Bundeslebensmittelschlüssel (BLS), Version 4.0 — Deutsche Nährstoffdatenbank. Karlsruhe. DOI: 10.25826/Data20251217-134202-0

License: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.de). The data has been processed and shortened for this app (changes to the original): only code, name and 8 nutrients per 100 g are kept, rounded to 2 decimals; traces and values below the limit of detection are stored as 0, missing values stay unknown; drinks are additionally marked as liquids. The bundled file `Elyra_Vita/Resources/BLSCatalog.json` remains under CC BY 4.0.

It is generated with `python3 -I Tools/bls_import.py <BLS_4_0_Daten_2025_DE.xlsx> Elyra_Vita/Resources/BLSCatalog.json`; the original files (from [blsdb.de](https://blsdb.de/download)) are not part of this repository.

Branded products come from [Open Food Facts](https://openfoodfacts.org) ([ODbL](https://opendatacommons.org/licenses/odbl/1-0/)).

## Project structure

```text
Elyra_Vita/
├── App/                  app entry, root view, navigation, SwiftData schema
├── Configuration/
├── Features/
│   ├── Today/
│   ├── Nutrition/
│   ├── Recipes/
│   ├── Planning/
│   ├── Habits/
│   ├── Health/           water and weight trends and logbooks
│   ├── Analysis/
│   └── Settings/
├── Resources/
└── Shared/
    ├── Components/
    ├── Services/         backend and sync, HealthKit
    └── Watch/            messages between iPhone and Apple Watch
Elyra_VitaWatch/          Apple Watch app
Elyra_VitaWatchWidgets/   watch complications
Packages/PasukiUI/        shared UI package
supabase/                 database migrations and checks
Tools/                    food catalogue import
docs/
```

The project is organized by feature so that each area can grow independently. Shared components and styling are kept separate from feature-specific screens.

## Architecture principles

Elyra Vita follows a simple SwiftUI architecture designed to remain approachable while the project grows:

- `ContentView` owns app-level navigation and shared state.
- Feature views are responsible for arranging their own screens.
- Reusable components focus on one visual or functional responsibility.
- SwiftData models contain persistent application data.
- Appearance values such as the accent colour flow down through the SwiftUI environment.
- Shared modifiers provide consistent styling across the app.

This separation keeps the UI easier to understand and makes individual components simple to preview and test.

## Getting started

### Requirements

- macOS with Xcode installed
- An iOS Simulator or a connected iPhone
- A valid Apple developer setup for running on a physical device

### Run the project

1. Clone the repository.

   ```bash
   git clone https://github.com/pasukistudio/elyra-vita.git
   cd elyra-vita
   ```

2. Open `Elyra_Vita.xcodeproj` in Xcode.

3. Select the `Elyra_Vita` scheme.

4. Choose an iOS Simulator or connected device.

5. Build and run with `⌘R`.

## Testing

The repository includes separate unit-test and UI-test targets:

- `Elyra_VitaTests`
- `Elyra_VitaUITests`

Run the test suite in Xcode with:

```text
⌘U
```

The project can also be built from the command line:

```bash
xcodebuild \
  -project Elyra_Vita.xcodeproj \
  -scheme Elyra_Vita \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

## Roadmap

- Account and synchronisation in release builds, including account deletion and privacy information
- Synchronisation of recipes, habits and nutrition entries
- Sign-in with an e-mail code
- Accessibility and localization improvements
- Expanded unit and UI test coverage

## Learning project

Elyra Vita is also a practical learning project. The code is intentionally developed in understandable steps rather than hiding everything behind complex abstractions.

The goal is to learn how Swift and SwiftUI work in real application code:

- how state flows through a view hierarchy
- how reusable components are designed
- how SwiftData models are stored and queried
- how navigation and sheets are presented
- how previews support iterative UI development
- how a project can be structured for long-term maintenance

## License

This project is currently private property of Pasuki Studio. No open-source license has been granted yet.

## Author

Created by [Pasuki Studio](https://github.com/pasukistudio).
