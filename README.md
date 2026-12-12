<div align="center">

# 📚 OpenShelf

**A personal library tracker built with Flutter & Firebase**

*Track what you've read. Plan what's next. Own your reading life.*

![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?style=flat-square&logo=flutter)
![Firebase](https://img.shields.io/badge/Firebase-Firestore-FFCA28?style=flat-square&logo=firebase)
![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20iOS%20%7C%20Web%20%7C%20Windows-lightgrey?style=flat-square)
![Tests](https://img.shields.io/badge/tests-31%20passing-brightgreen?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-green?style=flat-square)

</div>

---

> **TL;DR** — Scan a book's barcode, and OpenShelf fills in the title, author, publisher, pages and genres for you. If the global book APIs have never heard of it (very common for Bengali books), it falls back to a **30,000+ book catalogue** that crawls four publisher websites every morning. ☕

---

## ✨ Features

| | Feature | What it does |
|---|---|---|
| 📖 | **Library** | Add books with title, author, publisher, pages, genres and notes |
| 📝 | **TBR shelf** | A separate "To Be Read" pile for what's next |
| ✅ | **Read tracking** | Mark books read with a date, unmark anytime |
| 📊 | **Stats dashboard** | Total books, pages read, books read this month |
| 🔍 | **Search & filter** | By author, publisher, genre, read status, or this month |
| ↕️ | **Sort** | By date added, name, or page count |
| 📄 | **PDF export** | A beautifully typeset library manual |
| 💾 | **Import / Export** | Back up and restore your library as JSON |
| ☁️ | **Cloud sync** | Across devices via Firebase Firestore |
| 🔐 | **Auth** | Email/password and Google Sign-In |
| 📷 | **ISBN scan** | Barcode scanner → automatic metadata lookup |
| 🌗 | **Dark & light theme** | Because your eyes matter |

### 🔎 The ISBN lookup, explained

Give OpenShelf an ISBN and it goes on a little treasure hunt:

1. **Google Books** and **Open Library** are queried in parallel.
2. Results are **merged field-by-field** with provenance, so you can see who said what and when sources disagree.
3. If the APIs come back empty-handed, the **publisher catalogue** (bundled + downloaded) is searched as a fallback.
4. The result is cached, so scanning the same book twice is instant.

No data is ever invented: a missing field stays missing. 🕵️

---

## 🛠️ Tech Stack

| Layer | Technology |
|---|---|
| Framework | Flutter |
| State management | Provider |
| Database | Cloud Firestore |
| Auth | Firebase Auth + Google Sign-In |
| ISBN scanning | `mobile_scanner` |
| Metadata sources | Google Books · Open Library · publisher catalogues |
| PDF generation | `pdf` + `printing` |
| Fonts | Space Grotesk · Inter (Google Fonts) |

---

## 🏗️ The Catalogue Pipeline

Because many Bengali books are invisible to the big APIs, OpenShelf ships its own catalogue pipeline:

```mermaid
flowchart LR
    A[Publisher websites] -->|crawl| B[GitHub Actions<br/>daily 08:00 IST]
    B --> C[crawler JSON files]
    C --> D[assets/catalogues]
    B -->|commit| E[(GitHub repo)]
    D --> F[App bundled assets]
    E -->|raw.githubusercontent| G[App runtime download]
    G --> H[Disk cache]
    F --> I[ISBN lookup]
    H --> I
```

**The cast of characters** (all in [`boichitro-daily-crawler/`](boichitro-daily-crawler/)):

| Publisher | Source | Books |
|---|---|---:|
| Ananda Publishers | [anandapub.in](https://www.anandapub.in) | 3,384 |
| Patra Bharati | [patrabharati.com](https://www.patrabharati.com) | 747 |
| Patrapath | [patrapath.com](https://www.patrapath.com) | 80 |
| Boichitro (aggregator) | [boichitro.in](https://boichitro.in) | 25,952 |
| **Total** | | **~30,163** |

- ⏰ A GitHub Actions workflow (`.github/workflows/daily-crawlers.yml`) crawls every day at **08:00 IST**, syncs the JSON into `assets/catalogues/`, and commits it.
- 📲 The app downloads the latest catalogues from GitHub at launch (once a day, ETag-aware) and caches them. Offline? The bundled copies still work.
- 🧩 Every crawler outputs the same schema: `id`, `isbn`, `title`, `author`, `publisher`, `pages`, `genres`.

<details>
<summary><b>🛠️ Running the crawlers yourself</b></summary>

```bash
cd boichitro-daily-crawler/ananda-crawler
pip install -r requirements.txt
python crawler.py

# then push the fresh JSON into the app's assets
python boichitro-daily-crawler/sync_assets.py
```

Each publisher folder is its own little project with its own tests and README. See [`boichitro-daily-crawler/README.md`](boichitro-daily-crawler/README.md).
</details>

---

## 🚀 Getting Started

### Prerequisites

- Flutter SDK `^3.12.0`
- A Firebase project with Firestore and Authentication enabled

### Setup

**1. Clone the repo**
```bash
git clone https://github.com/karfa113/OpenShelf.git
cd OpenShelf
```

**2. Configure Firebase**

Install the FlutterFire CLI and run:
```bash
dart pub global activate flutterfire_cli
flutterfire configure
```
This generates `lib/firebase_options.dart` and `android/app/google-services.json`.

**3. Set Firestore security rules**

In the Firebase Console → Firestore → Security tab:
```
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /users/{userId}/{document=**} {
      allow read, write: if request.auth != null && request.auth.uid == userId;
    }
  }
}
```

**4. Install dependencies & run**
```bash
flutter pub get
flutter run
```

---

## 📁 Project Structure

```
lib/
├── models/           # Book, BookMetadata, provenance
├── providers/        # LibraryProvider, AuthProvider, ThemeProvider
├── screens/          # Home, Library, TBR, BookDetail, AddBook,
│                     # Settings, Login, ISBN scanner
├── services/         # Firestore & local storage, auth, ISBN utils
│   └── metadata/     # Google Books, Open Library, publisher catalogue,
│                     # merger, cache, runtime catalogue store
├── widgets/          # BookTile, GenreChipInput, FilterSheet, StatTile,
│                     # ISBN entry dialog
├── theme/            # Colors & theme
└── main.dart

boichitro-daily-crawler/   # Python crawlers + GitHub Actions workflow
assets/catalogues/         # Bundled publisher catalogues (~8 MB)
.github/workflows/         # Daily crawl automation
```

---

## 🧪 Testing

```bash
flutter test          # app: ISBN utils, metadata merger, lookup, catalogues
pytest -q             # crawlers: run from each crawler folder
```

---

## 📄 License

MIT © 2026 OpenShelf

<div align="center">

*Built with ☕, 📚 and a small army of Python crawlers.* 🐍

</div>
