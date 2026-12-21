# Licenční pravidla pro kód a assety

Cíl: repozitář musí jít **kdykoli přepnout na veřejný** a vše v něm musí být
distribuovatelné pod licencí projektu (MIT) nebo pod licencí, která to výslovně dovoluje.

## Povolené licence

| Typ | Povoleno | Podmínky |
|---|---|---|
| Kód | MIT, Apache-2.0, BSD-2/3-Clause, Zlib, ISC, Unlicense, CC0 | zachovat copyright a text licence |
| Kód (jen závislost) | MPL-2.0 | používat beze změn jako závislost (např. godot-rust) |
| Assety (fotky, textury, modely, zvuky) | vlastní tvorba, CC0, CC BY 4.0, CC BY-SA 4.0 | u BY/BY-SA uvést autora; BY-SA odvozená díla pod stejnou licencí |
| Data desek (geometrie plošného spoje) | vlastní tvorba, CC0, CC BY, CC BY-SA, CERN-OHL-1.2 | jen v oddělené složce se souborem `LICENSE.md` (autor, zdroj, změny); odvozená data pod stejnou licencí. Kód, který je čte, zůstává MIT. Nyní `game/board/250469/` z KiCad repliky od bwacka (schválil Honza 2026-12-21) |
| Fonty | OFL-1.1, CC0, MIT | |
| Dokumenty | vlastní text, CC0, CC BY, veřejné dílo | jinak jen odkaz (URL), nekopírovat |

## Zakázané

- **GPL, LGPL, AGPL** a vše od nich odvozené (VICE, reSID, `resid-rs`, `zinc64` ...).
  Smí se používat jen externě jako reference chování, nikdy jako zdroj kódu.
- **ROM a firmware Commodore** (KERNAL, BASIC, CHARGEN, ROM 1541, ...). Chráněno
  autorským právem. Hra je načítá z cesty zadané uživatelem.
- Licence „jen pro nekomerční použití“ (CC BY-NC), „no derivatives“ (CC BY-ND),
  obrázky a skeny z webu bez uvedené licence, assety z obchodů s licencí jen pro
  použití ve hře, ale ne pro redistribuci zdrojových souborů.
- Hry, dema a obrazy disket/kazet třetích stran.

## Postup při přidání cizí věci

1. Ověřit licenci u zdroje (soubor LICENSE, stránka assetu). Nespoléhat na odhad.
2. Zapsat položku do [`THIRD_PARTY.md`](../THIRD_PARTY.md): co, kde v repu, zdroj (URL),
   autor, licence, datum ověření, případné změny.
3. U kódu zachovat původní hlavičky a text licence (např. `third_party/<nazev>/LICENSE`).
4. U Rust závislostí stačí položka v `Cargo.toml`; povolené licence se kontrolují
   nástrojem `cargo-deny` (zavést spolu s prvním Rust crate).
5. Pokud licence nejde ověřit, věc se do repozitáře nepřidává.

## Vlastní fotky a tvorba

Fotky, modely a texty vytvořené pro projekt spadají pod licenci projektu, pokud
v `THIRD_PARTY.md` není uvedeno jinak (např. fotky pod CC BY 4.0).

## Kontrola před zveřejněním

- `THIRD_PARTY.md` pokrývá každý cizí soubor.
- V historii gitu nejsou ROM ani jiné zakázané soubory (smazání v novém commitu nestačí,
  zůstávají v historii; je nutné přepsat historii, proto je lepší je vůbec necommitovat).
- `.gitignore` blokuje typické ROM a obrazy médií.
