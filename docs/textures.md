# Fotky dílů jako textury (#20)

Horní strana dílu na desce i v ruce může místo šedého kvádru ukázat
skutečnou fotku. Kód: `game/scripts/part_textures.gd`, seznam fotek:
`game/textures/parts/parts.cfg`.

## Jak fotit

- Kolmo shora, rovnoměrné rozptýlené světlo, bez odlesků, potisk čitelný.
- Čip klidně s nožičkami; do textury jde jen plastové tělo (nožičky kreslí hra).
- Víc dílů na jedné fotce nevadí, ořezává se každý zvlášť.
- Ke každé fotce: zdroj a licence (vlastní = „own photo“, MIT). Cizí fotky
  jen s licencí, která dovoluje úpravy a šíření (CC0, CC BY, CC BY-SA
  s uvedením), a zápis do `THIRD_PARTY.md`.

## Jak z fotky udělat texturu

```
tools/part_photo.py fotka.jpg game/textures/parts/vic_8565.png \
    --quad 812,403,2410,388,2421,941,820,958 --mm 52.6x16.3 --level
```

`--quad` jsou čtyři rohy horní plochy pouzdra v pixelech fotky: nejdřív roh
u pinu 1 (výřez) vlevo nahoře, pak po směru hodin. Výstup má delší stranu
vodorovně, pin 1 vlevo, 16 px/mm (`--px-mm`). `--level` vyrovná barevný
nádech. Potřebuje jen Pillow.

## Zápis do hry

Do `parts.cfg` sekci pro fotku: `file`, `match` (podřetězce čísla dílu,
např. `"8565"`) nebo `designators` (přesně `U7`), `source`, `license`.
Sekce `[rotation]` otáčí fotku na desce o stupně po směru hodin při pohledu
shora (0 = pin 1 vlevo, 90 = pin 1 vzadu); bez ní dostane svislý díl 90.

Díl s nečitelným potiskem v zakázce (`unreadable`) fotku nedostane, aby
neprozradil číslo. Termokamera fotky skryje. Po přidání PNG spusť
`scripts/dev-build.sh` (import Godotu) a commitni i vzniklý `*.png.import`.
Test v `game/tests/run_tests.gd` hlídá, že každá fotka v seznamu jde načíst
a má zdroj i licenci.

## Fotka celé desky

Jedna fotka celé desky shora stačí na povrch desky i na vršky všech dílů:
hra z ní každému dílu vyřízne jeho obdélník (`pos_mm`, `size_mm` z TOML).
Díl s vlastní fotkou v `parts.cfg` dostane tu vlastní.

```
tools/board_photo.py assets/photos/250469-revB/c64c_250469.jpg \
    game/textures/parts/board_250469.jpg \
    --map 5.2509,28.93,5.0116,60.08 --board 371x126
```

`--map` převádí milimetry desky na pixely fotky (`px = a·mm + b` pro x a y),
napasované podle středů velkých čipů. V `parts.cfg` pak sekce `[board]`
s `file`, `source`, `license`.

Vyjmutý díl odkryje nakreslené prázdné místo: nepájivá maska, pocínované
plošky a prázdné díry (u DIP dvě řady po 2,54 mm), obrys potiskem.

## Fotky bez licence: jen lokálně

Fotky z webu nebo z aukcí (bez licence, která dovoluje šíření) do gitu
nepatří. Dej je do `game/textures/local/` se stejným `parts.cfg` (tahle
složka je v `.gitignore`); hra je načte, když tam jsou, a jejich záznamy
i `[board]` mají přednost. Originály do `assets/photos/local/` (také
ignorované). Do repa jde až vlastní fotka.

## Elektrolyty

Elektrolytické kondenzátory se nefotí: hra je kreslí sama (válec v modrém
rukávu s proužkem mínus, nahoře hliník s křížem; axiální C63 leží).
