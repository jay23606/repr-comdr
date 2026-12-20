# Jak hlásit chyby a nápady (backlog)

Backlog projektu jsou [GitHub Issues](https://github.com/slesinger/repr-comdr/issues).
Každá chyba nebo nápad = jeden issue. Nemusí se implementovat hned.

## Štítky

| Štítek | Význam |
|---|---|
| `bug` | Něco nefunguje, jak má. |
| `nápad` | Nová funkce nebo vylepšení. |
| `zaparkováno` | Zapsáno, ale **zatím se neimplementuje**. Vrátíme se k tomu při prioritizaci. |
| `P1` | Dělat co nejdřív. |
| `P2` | V dohledné době. |
| `P3` | Někdy, až bude čas. |

## Postup

1. **Zápis:** nový issue dostane `bug` nebo `nápad`. Když se to nemá dělat hned, přidá se `zaparkováno`.
   Hlásit jde přímo na GitHubu, nebo zprávou v projektovém chatu (Claude issue založí).
2. **Prioritizace:** jednou za čas projdeme zaparkované issues
   ([filtr](https://github.com/slesinger/repr-comdr/issues?q=is%3Aopen+label%3Azaparkov%C3%A1no))
   a každému dáme `P1`/`P2`/`P3`.
3. **Realizace:** na issue se začne pracovat až po odebrání `zaparkováno`. Pořadí určuje priorita.
   Bez priority se vychází z `P3`.

Pravidla pro licence kódu a podkladů jsou v [docs/LICENSING.md](docs/LICENSING.md).
