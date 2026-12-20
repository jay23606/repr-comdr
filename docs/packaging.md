# Balíčky pro distribuci

Hotové balíčky hry dělá `scripts/package.sh`. Vše se skládá do `build/`
(v `.gitignore`), archivy k rozeslání jsou v `build/dist/`.

```
scripts/package.sh linux            # build/dist/repr-comdr-<verze>-linux.tar.gz
scripts/package.sh windows          # build/dist/repr-comdr-<verze>-windows.zip
scripts/package.sh macos            # build/dist/repr-comdr-<verze>-macos.zip (.app)
scripts/package.sh web              # build/dist/repr-comdr-<verze>-web.zip
scripts/package.sh linux windows    # víc cílů najednou; `all` = všechny čtyři
```

Volby: `--install-godot` (stáhne Godot a export šablony, ~1 GB, ověří SHA-512),
`--debug` (ladicí build knihovny i exportu), `--no-test` (přeskočí `cargo test`).

Co skript dělá: `cargo test`, debug build knihovny pro editor, import projektu,
pak pro každý cíl release build Rust knihovny na místo, které čeká
`game/repr_comdr.gdextension`, export Godotem podle `game/export_presets.cfg`
a zabalení spolu s `LICENSE`, `THIRD_PARTY.md` a `VERSION.txt` (verze z
`Cargo.toml` + commit). Testovací skripty `game/tests/` se do balíčku nedávají.

Verze Godotu je v `GODOT_VERSION` (stejně jako v `dev-build.sh` a CI). Šablony
exportu musí přesně odpovídat verzi editoru.

## Co je potřeba podle cíle

| Cíl | Kde stavět | Navíc potřeba |
|-----|------------|---------------|
| Linux x86_64 | Linux | nic |
| Windows x86_64 | Linux (křížově) nebo Windows (Git Bash) | Linux: `sudo apt install gcc-mingw-w64-x86-64` |
| macOS universal | Mac, nebo GitHub workflow | Mac: Xcode Command Line Tools |
| Web | Linux | Rust nightly + emsdk 3.1.74 (viz níže) |

### macOS

Knihovna pro macOS se staví na Macu (Apple Silicon + Intel, spojí `lipo`).
Bez Macu jsou tři cesty:

1. **GitHub workflow „Package“** (doporučeno): na GitHubu *Actions → Package →
   Run workflow*. Postaví Linux, Windows i macOS (na macOS runneru) a hotové
   archivy nechá jako artefakty běhu. Spouští se i při pushnutí tagu `v*`.
2. `MACOS_DYLIB=/cesta/librepr_godot.dylib scripts/package.sh macos` s
   knihovnou postavenou jinde (např. z artefaktu workflow).
3. `cargo-zigbuild` (experimentální, neověřeno).

Balíček je podepsaný jen ad-hoc a není notarizovaný. Hráč ho musí poprvé otevřít
přes pravé tlačítko → *Otevřít*, případně `xattr -cr repr-comdr.app`. Pro
notarizaci je potřeba Apple Developer účet (99 USD/rok), řeší se v presetu
`macOS` (`codesign/*`, `notarization/*`).

### Windows

`.exe` není podepsaný, SmartScreen proto při prvním spuštění varuje
(*Další informace → Přesto spustit*).

### Web (experimentální, zatím nefunguje)

Web podpora v godot-rust je experimentální. **Stav 2026-12-20:** build knihovny
padá v `godot-core` 0.5.6 na kontrole velikosti `Variant` pro 32bitový wasm
(`static_assert_eq_size_align!(RustVariant, OpaqueVariant)`), tj. chyba na straně
godot-rust, ne u nás. Skript i preset jsou připravené, rozjede se po opravě
upstream. Jednorázová příprava:

```
git clone https://github.com/emscripten-core/emsdk.git ~/emsdk
~/emsdk/emsdk install 3.1.74 && ~/emsdk/emsdk activate 3.1.74
source ~/emsdk/emsdk_env.sh      # v každém novém terminálu
```

Nightly Rust (`rust-src`, cíl `wasm32-unknown-emscripten`) si skript doinstaluje
sám. Prebuilt API godot-rust je jen 64bitové, proto web build používá
`api-custom` (API se generuje z editoru Godot) a `--no-default-features`;
desktop používá výchozí feature `native` (`api-4-7`). Flag
`-Z emscripten-wasm-eh=false` z návodu godot-rust současný nightly už nezná. Knihovna se staví bez vláken (feature `web` v `crates/repr-godot`) a preset
`Web` má *Thread Support* vypnutý, takže hra běží i na hostingu bez speciálních
hlaviček (COOP/COEP), např. itch.io. Projekt používá renderer Forward+; na webu
Godot automaticky přepne na Compatibility, vzhled se proto může lišit.
Lokálně vyzkoušet: `cd build/web && python3 -m http.server`.

## Ověřeno

Linux a Windows balíčky postavené na Linuxu (Godot 4.8); Linux balíček po
rozbalení běží headless bez chyb. Windows `.exe` zatím nikdo nespustil.
macOS ověří první běh workflow „Package“. Web viz výše.
