# poly play – music player

En lille, enkel musikafspiller til macOS. Peg den på din musikmappe, browse kunstner → album → numre og spil. Ingen historik, ingen playlister, intet bibliotek at vedligeholde. Plus en favoritliste med internetradio.

- Formater: mp3, mp4, m4a (aac og alac), wav, flac (og aiff)
- Kræver macOS 12 Monterey eller nyere, Apple silicon eller Intel

## Film

- Træk en film ind på displayet, eller tryk **open** ⏏ yderst til højre.
- Formater: mp4, mov, m4v og mkv med H.264 eller HEVC (H.265), op til 4K.
- Kan Macen afkode filen i hardware, gør den det. Ellers (fx 10-bit HEVC på Intel-Macs før 2017) afkoder FFmpeg på alle kerner, og billeder springes over hvis den kommer bagud, så lyden altid kører rent. Infobjælken viser "hardware" eller "software (alle kerner)".
- Lyd i mkv: AAC, AC-3, E-AC-3, DTS, TrueHD, FLAC, Opus m.fl. (via et lille FFmpeg-udsnit, LGPL).
- Undertekster: læg `film.srt` (eller `film.da.srt`) i samme mappe som `film.mkv`, så vises de automatisk.
- Dobbeltklik på billedet eller ⌘F = fuld skærm. Esc eller dobbeltklik = tilbage.
- Mellemrum = pause · ← / → = 5 s (hold nede: 10 s ad gangen) · stop = luk filmen.
- I fuld skærm: bevæg musen for at se tidslinjen; den forsvinder igen efter 2,5 s.

## Byg via GitHub

1. Opret et nyt repo og læg hele denne mappe i det (husk den skjulte mappe `.github`).
2. Push til `main`. Fanen **Actions** bygger automatisk appen. Første gang tager det 10–15 min, fordi FFmpeg-udsnittet bygges; derefter genbruges det (3–5 min).
3. Åbn den færdige kørsel og hent **PolyPlay** under *Artifacts*. Det er en zip med `PolyPlay.app`.
4. Vil du have en rigtig download-side: lav et tag, fx `git tag v1.0 && git push --tags`, så bliver zip'en lagt på en GitHub Release.

## Første gang du åbner den

Appen er ikke signeret med et Apple-udviklercertifikat, så macOS siger måske, at den "ikke kan åbnes":

- Træk `PolyPlay.app` over i **Programmer**.
- Højreklik → **Åbn** → **Åbn**. Kun første gang.
- Hvis macOS stadig siger nej: *Systemindstillinger → Anonymitet og sikkerhed → Åbn alligevel*.
  Eller i Terminal: `xattr -dr com.apple.quarantine "/Applications/PolyPlay.app"`

## Brug

| | |
|---|---|
| **file › choose music folder … ⌘O** | peg på din musikmappe (huskes; appen spørger selv første gang) |
| klik | markér kunstner / album / nummer |
| dobbeltklik | spil album eller nummer |
| skriv bogstaver | hop i den aktive kolonne (fx "po" → portishead) |
| ⌘ + ↑ ↓ ← → | bevæg dig i kataloget: ↑ ↓ flyt markering · ← → skift kolonne (↑ ↓ virker også uden ⌘) |
| return | spil det markerede · mellemrum = afspil/pause |
| ← / → | spol i nummeret: 5 s (hold nede: 10 s ad gangen) |
| ◀◀ ▶❚❚ ▶▶ (F7–F9) | Apple-tastaturets medietaster: forrige / afspil-pause / næste (film: ±10 s) |
| **volume** | træk op/ned (eller til siden). Dobbeltklik på balance = midten |
| **shuffle** / **repeat** | tilfældig rækkefølge / start forfra |
| **display › classic / mpc** (⌘1 / ⌘2) | to udseender af displayet: **classic** (grønt med 7-segment tæller, spektrum og eq) eller **mpc** (karakter-lcd med L/R-meter, ingen eq). Valget huskes |
| **contrast** | lille drejeknap ved open (kun mpc): skru ned, og baggrunden løftes og skriften svækkes – som på en akai s1000. Dobbeltklik = midten. Lange stream-titler ruller tegn for tegn i mpc-displayet. Gemt finesse: **⌘-klik** skifter lcd-farve (gulgrøn på sort, rød, blå, hvid på sort, sort på hvid, gul mpc1000, turkis oled mpc500), **højreklik** viser farverne |
| **eq** / **vu** | classic-displayet, nederst til højre: skift mellem spektrum og 10-bånds EQ. Træk i håndtagene (±12 dB), dobbeltklik nulstiller et bånd, **flat** nulstiller alle. EQ virker på musikfiler og mkv-film – også når mpc-displayet er valgt |
| favourite streams | klik for at spille. Indsæt et link (`https://…`, også `.pls`/`.m3u`) og tryk **+ add**. Skriv evt. et navn foran linket: `dr p6 https://…`. Højreklik for at omdøbe eller slette |

| ⌘W | skjuler vinduet – musikken spiller videre. Klik på ikonet i dock'en for at få det frem. ⌘Q lukker |
| træk ≡ | flyt en stream op eller ned i listen |

Arkivet huskes mellem gangene (`~/Library/Application Support/PolyPlay/library.json`), så listen er der med det samme. Bagefter tjekker appen mappen i baggrunden og læser kun nye eller ændrede filer.

Album = én mappe. Kunstner, album og titel læses fra filernes tags; mangler de, bruges mappenavnene (`kunstner/album/01 titel.mp3`).
Cover hentes fra filens tags, fra et billede i albummappen (`cover.jpg`, `folder.jpg` …), og ellers fra Apples musikdatabase på nettet (iTunes Search). Et hentet cover lægges som `cover.jpg` i albummappen (aldrig oven i et billede der allerede ligger der) og gemmes også i `~/Library/Application Support/PolyPlay/covers`. Er et cover forkert: slet `cover.jpg` i albummappen og covers-mappen, så hentes det igen.

## Byg lokalt (valgfrit)

Med Xcode eller Command Line Tools installeret:

```bash
bash scripts/bundle.sh
open "build/PolyPlay.app"
```

## Visuals

Flydende, varme og falmede visuals (boards of canada-agtigt: dæmpet farve, filmkorn, bløde crossfades), bundet til nummerets officielle musikvideo, koblet til musikken (Core Image på grafikkortet). Ingen tekst – kun billedet.

- **starter af sig selv** når musikken spiller og Mac'en ikke er rørt: efter **2 min** i playerens vindue, efter **5 min** i fuld skærm. **Klik på coveret** starter dem i vinduet; **dobbeltklik på coveret** eller **⌘F** går direkte i fuld skærm. Enhver tast, klik eller musebevægelse stopper dem.
- **bundet til den officielle musikvideo:** for hvert nummer hentes nummerets officielle musikvideo (Apples ~30 s klip, lovligt, ingen konto), og visuals bygges af billeder trukket ud af klippet i rækkefølge, så det føles som videoen – naturligt og dynamisk, men bearbejdet.
- **billeder af kunstneren:** coveret (kun et af mange), billederne fra nummerets (eller albummets) side på Wikipedia, koncertfotos fra albummets tid (Wikimedia Commons) kunstnerens egen Wikipedia-side, alle frie billeder af kunstneren på Commons, pressefoto (Deezer) og udgivelser fra samme periode (Apples musikdatabase). Billeder med politisk indhold (demonstrationer, valg, flag, krig o.l.) sorteres fra.
- **greb fra videoredigering:** langsom push-in og lange dissolves · dobbelteksponering af to billeder · sort-hvid med høj kontrast og lysglimt på slaget · monotone i kold sort-blå/grå med fokus-træk på slaget · diptykon i 2.35:1 med klip på takten · ude af kontekst: små udsnit forstørret op, nyt udsnit på hvert slag · grafiske brud: hårde sorte/hvide bjælker på slaget · let signal-glitch (kun i hård musik). Ingen bøjning af billedet.
- **rytmen læst på forhånd:** for filer analyseres hele bølgeformen, når nummeret starter: stortrommer, tempo, slag og 1-slaget i takten. Klip og billedskift lander præcist på 1-slaget, dissolves starter i god tid og er færdige lige på slaget, og de grafiske brud følger de rigtige stortrommer. Streams bruger den levende måling.
- **kobling til lyden:** stortrommen findes af bassen; diskanten giver korn; tempo og energi vælger greb (rolig musik: dissolves og dobbelteksponering; hård musik: kontrast, klip og glitch). Sceneskift hver fjerde takt (roligt og subtilt) med et koldt, hvidt flash.

## Beskyttelse af koden

Ingen app på en fremmed Mac kan gøres umulig at knække, men PolyPlay er gjort
svær at dele og nem at spore:

- **Licens** — se `LICENSE.txt`. Koden er ikke open source; al deling kræver tilladelse.
  Ophavsret og "all rights reserved" står også i appens Info.plist.
- **Vandmærke** — hver build stemples (`scripts/stamp.sh`) med ejer + et unikt
  build-id, bagt ind i binæren. En lækket kopi kan spores tilbage.
- **Symboler fjernet** — `strip` tager interne navne ud af den færdige binær.
- **Anti-tamper** — appen tjekker sin egen kodesignatur ved start. Er den patchet
  eller re-signeret, nægter den at køre (`Protection.swift`).
- **Enhedslås (valgfri)** — slås til med `POLYPLAY_LOCK=1`. Appen binder sig til
  den Mac, den først aktiveres på; en kopi på en anden Mac beder om en
  aktiveringskode. Dine egne Macs aktiverer du ved i aktiveringsfeltet at skrive
  build-hemmeligheden (`POLYPLAY_SECRET`), som så viser den gyldige kode.

### Sådan bygger du en beskyttet udgave
1. I GitHub: **Settings › Secrets and variables › Actions**
   - secret `POLYPLAY_OWNER` = dit navn
   - secret `POLYPLAY_SECRET` = en lang, hemmelig streng (del den aldrig)
   - variable `POLYPLAY_LOCK` = `1` for enhedslås (udelad for kun vandmærke + anti-tamper)
2. Gør repoet **privat** (Settings › General › Danger Zone).
3. Udlever kun den færdige `PolyPlay.app`, aldrig kildekoden.

Signér og notarisér eventuelt appen med en Apple Developer-konto, så den åbner
uden advarsler og bekræftes at komme fra dig.
