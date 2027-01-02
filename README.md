<div align="center">

<img src="./.github/assets/logo.svg" alt="Atreides Circle logo" width="96"/>

# Atreides Circle

**Manga, novels and books in one app.**<br>
Read them, track them, and share them with a few friends.

Android 8.0 or newer, iOS 16 or newer · [Apache-2.0](./LICENSE) · Built on [Mihon](https://github.com/mihonapp/mihon)

<img src="./.github/assets/today.png" alt="Today page with the book you are reading, today's minutes and your notebook" width="24%"/>
<img src="./.github/assets/library.png" alt="Library with separate Manga, Novels and Books tabs" width="24%"/>
<img src="./.github/assets/reader.png" alt="Text reader with a highlighted word" width="24%"/>
<img src="./.github/assets/dictionary.png" alt="Dictionary open over the page being read" width="24%"/>

</div>

This is [Atreides](https://github.com/CipheredShadow/Atreides) with **Circle** added: one private space for a small group of friends. It installs next to Atreides as its own app.

## Circle

Circle is the fourth tab in the library.

- **Our shelf:** recommend a title to everyone or to chosen friends, with a note and a rating. Each card shows how far everyone is.
- **Together:** who is reading what, and who is in your Circle.
- **Notes:** every comment in one place.
- **Comments where they belong:** hold a word in a novel or EPUB, or a spot on a manga or PDF page, and tap **Comment**. Friends see it marked at the same place, and can reply or settle it.
- **No spoilers:** a comment stays closed until you reach its place. You can also keep one closed until a chapter or a date.

Comments only show when you open a title with **Read in Circle**. Opened from your own library, it reads as it always did.

### Sharing with friends

**Version 0.23.0 keeps everyone up to date by itself. It is still being tested, so the APK under releases is 0.22.0, which sends files instead.**

One of you runs a small server on Cloudflare's free plan. [Setting it up](./docs/circle/CLOUDFLARE_DEPLOYMENT.md) is done once, and up to five people can join:

1. Open **Library > Circle**, tap **Invite a friend** and send them the invitation.
2. They paste it under **Library > Circle** and pick a name.
3. From then on, recommendations, comments and reading status arrive as they happen. What you write without internet is sent later.

[How Circle works](./docs/circle/CIRCLE_SETUP.md) has the details. The server keeps your recommendations, comments and the reading status of shared titles, but never the books themselves. Everyone needs their own copy of a title. Comments on a line match best when everyone uses the same source or the same file. The iPhone app still sends files, so it can't join a Circle with a server yet.

## What else it does

### One library, three shelves

Manga, novels and books each have their own tab, progress and trackers. Manga counts chapters, while novels and books show how much you have read.

### Read from

| | Where it comes from |
|---|---|
| **Manga** | Mihon and Tachiyomi extensions, or your own files (CBZ, ZIP, RAR, 7z, EPUB and image folders) |
| **Novels** | [LNReader](https://github.com/lnreader/lnreader) extensions |
| **Books** | EPUB and PDF files from a folder on your phone or from your Dropbox |
| **Paper books** | Look one up on Open Library, then time your reading and log pages |

Atreides Circle comes with no extensions and no content. You add your own.

### A reader made for text

- Text size, line height, margins, fonts and seven page colours
- Read aloud, search, a contents list, and the time left in the chapter
- Highlights, notes and quotes, collected in a notebook
- An English dictionary with about 128,000 words and phrases that works offline. Hold a word and tap **Define**

### Track what you read

| Tracker | Manga | Novels | Books |
|---|:---:|:---:|:---:|
| [MyAnimeList](https://myanimelist.net) | ✓ | ✓ | |
| [AniList](https://anilist.co) | ✓ | ✓ | |
| [NovelList](https://www.novellist.co) | | ✓ | |
| [Hardcover](https://hardcover.app) | | | ✓ |

There is also a yearly goal, a daily reading streak, half-star ratings, statistics, and import from Goodreads and StoryGraph.

### Bring your library

Atreides Circle restores `.tachibk` backups from Atreides and Mihon. Backups don't include your Circle.

## Get it

Download the APK from the [latest release](https://github.com/CipheredShadow/atreides-update/releases/latest) and open it on your phone. It is a test build for 64-bit ARM phones, so Android may warn about an unknown developer.

### iPhone

The iPhone app is a separate app with the same library, readers, trackers, dictionary and Circle. Its newest version is the one named **iPhone** under [releases](https://github.com/CipheredShadow/atreides-update/releases).

1. Download the `.ipa` file on a computer.
2. Open it with [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io), and sign in there with an Apple ID.
3. On the iPhone, trust that Apple ID under **Settings > General > VPN & Device Management**, and turn on **Settings > Privacy & Security > Developer Mode** if iOS asks for it.

With a free Apple ID the app has to be refreshed every 7 days. What is different from Android:

- Mihon and Tachiyomi extensions are Android apps, so an iPhone can't run them. Titles from a backup keep their progress and trackers, and manga can be read from CBZ and ZIP files.
- New chapters are looked for when you open the app, not while it is closed.
- There is no home screen widget, upcoming page or pure black theme, and the manga reader has fewer options.
- The app tells you about a new version, but you install it from the computer.

Its code is in [`ios`](./ios). GitHub builds and tests it, or use `xcodegen` and Xcode on a Mac.

### Building the Android app

You need JDK 21 and the Android SDK:

```sh
git clone https://github.com/CipheredShadow/atreides-update.git
cd atreides-update
./gradlew :app:assembleDebug
```

The APKs are saved in `app/build/outputs/apk/debug/`.

If you publish your own version, register it with [Dropbox](https://www.dropbox.com/developers/apps) and [Hardcover](https://hardcover.app/account/developer-apps), and put your own IDs in `gradle.properties`.

## Good to know

- Atreides Circle is a young personal project, so expect rough edges.
- With Atreides installed too, Android may ask which app to open after you log in to a tracker or Dropbox. Pick the one you started from.
- PDFs show as pages, so text size and fonts only apply to EPUBs and novels.
- Password-protected PDFs can't be opened.

Found a problem? [Open an issue](https://github.com/CipheredShadow/atreides-update/issues) here, not with Mihon. Its team doesn't maintain this app.

## Credits

Atreides Circle stands on other people's open-source work:

- [Mihon](https://github.com/mihonapp/mihon) and Tachiyomi, the app it is built from, and [everyone who contributed to it](https://github.com/mihonapp/mihon/graphs/contributors)
- [LNReader](https://github.com/lnreader/lnreader), for the text reader and novel extensions
- [Tsundoku](https://github.com/tsundoku-otaku/tsundoku), for the NovelList tracker
- [Open English WordNet](https://github.com/globalwordnet/english-wordnet), for the dictionary

Atreides Circle isn't affiliated with these projects or with any of the services and content providers it can connect to. It hosts no content.

The books in the screenshots are public-domain classics.

## Licence

<pre>
Copyright © 2015 Javier Tomás
Copyright © 2024 Mihon Open Source Project

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
</pre>
