# Architektura a struktura repozitáře

Stav: první prototyp (20. 12. 2026). Doplňuje [`SPEC.md`](SPEC.md), sekce 3.

## Struktura

```
Cargo.toml                 Cargo workspace
deny.toml                  cargo-deny: povolené licence (žádné GPL/LGPL/AGPL)
crates/
  c64-hw/                  simulační jádro (čistý Rust, bez Godotu, jde do WASM)
    src/board.rs           popis desky: součástky, piny, sítě (načítá TOML)
    src/fault.rs           vrstva závad (vlastní návrh)
    src/sim.rs             vyhodnocení: napájecí větve, signály, příznaky, měření
    src/pla.rs             paměťová mapa C64 podle PLA
    src/case.rs            případ opravy = deska + skryté závady + příběh zákazníka
    data/boards/250469.toml   deska ASSY 250469 (zatím NEOVĚŘENÁ data)
    data/cases/*.toml         případy oprav
  repr-godot/              GDExtension (godot-rust), jen převod typů pro Godot
game/                      Godot 4 projekt
  repr_comdr.gdextension   odkaz na knihovnu z target/
  scenes/, scripts/        3D stůl, UI
  tests/run_tests.gd       headless integrační testy
.github/workflows/ci.yml   CI
```

## Princip

- **Všechno chování HW je v `c64-hw`.** Godot jen kreslí a předává akce hráče.
  Díky tomu jde jádro testovat `cargo test` a později spustit ve webu (WASM).
- **Data desky a případů jsou v TOML**, ne v kódu. Nový případ = nový soubor
  v `data/cases/`; test `every_builtin_case_is_broken_and_fixable` hlídá, že je
  případ na začátku rozbitý a výměnou vadných dílů opravitelný.
- **Ověřenost dat.** Každá součástka má `verified = true/false`. Zatím je vše
  `false`: označení, čísla pinů i pozice jsou z paměti a z datasheetů a musí se
  ověřit podle schématu 250469 a fotek desky. Hra to u dílu ukazuje.
- **Napájení je řízené daty.** Sítě mají jmenovité napětí, pojistky a stabilizátory
  se vyhodnocují podle pinů IN/OUT a čip „běží“, jen když všechny jeho napájecí piny
  vidí svou větev. Proto třeba přerušená F1 na 250469 vypne jen SID (8580 bere 9 V),
  zatímco VIC-II 8565 jede na 5 V a obraz zůstane.

## Co umí první vertikální řez

- Případ 001: mrtvá PLA → LED svítí, černá obrazovka. Logická sonda ukáže,
  že sběrnice CPU pulzuje, ale /CE KERNAL ROM „plave“ (PLA ji neřídí).
- Případ 002: přerušená pojistka F1 → obraz OK, bez zvuku, chybí 9 V AC za pojistkou.
- Přístroje: multimetr DC/AC, logická sonda (low/high/pulsing/floating).
- Výměna součástky jen při vypnutém stroji. Přepětí ze zdroje (> 5,7 V) při
  zapnutí zničí PLA, takže výměna PLA bez opravy zdroje nepomůže.
- 3D stůl: deska, díly jako kvádry s popisky, TV, LED. Výběr dílu kliknutím.

## Další kroky (návrh pořadí)

1. **Ověřit data desky 250469** podle schématu a fotek (Honza / veřejné zdroje
   s licencí). Doplnit kompletní pinouty z datasheetů.
2. **Síťový model na úrovni součástek:** pasivní součástky (R, C, D), cesty a spoje
   jako prvky sítě, odpor a průchodnost pro multimetr, proudy a teploty
   (přehřívání). Jádro `sim.rs` se rozroste z „funkčních závislostí“ na
   řešení stejnosměrného obvodu napájení.
3. **Cyklová emulace:** CPU 6510 (kandidát `mos6502` BSD-3, nebo vlastní),
   PLA, CIA, VIC-II. Závady se pak propisují do skutečného běhu programu.
   Až poběží CPU, **vlastní diagnostická ROM pod MIT** (náhrada Dead Test)
   dá výsledky přímo ze simulace.
4. **Osciloskop** nad průběhy signálů z cyklové emulace.
5. **Fotky dílů jako textury** (vlastní fotky, evidované v `THIRD_PARTY.md`).
6. **Web:** jádro se už v CI kompiluje pro `wasm32-unknown-unknown`; export
   Godotu s GDExtension do webu (godot-rust `experimental-wasm`) ověřit zvlášť.

## Vývoj lokálně

```
cargo test --workspace                       # jádro
cargo build -p repr-godot                    # knihovna pro Godot
godot --headless --path game --import        # jednou: zaregistruje rozšíření
godot --path game                            # spustí hru
godot --headless --path game -s res://tests/run_tests.gd   # integrační testy
```

Potřeba: Rust stable, Godot 4.5 nebo novější (testováno na 4.8).

## Známé problémy

- Headless editor (`--import`) s načteným rozšířením spadne (SIGSEGV) **až při
  ukončení**, po úspěšném importu. Děje se na Godotu 4.7.2 i 4.8 s godot-rust 0.5.6;
  samotné testy a hra běží. CI návratový kód importu toleruje a ověřuje, že se
  rozšíření zaregistrovalo. Prověřit / nahlásit upstream.
