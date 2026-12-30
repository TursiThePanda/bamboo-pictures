# Problémy a odpovědi

## Chybí nový obrázek

- Síťová složka se čte každých pět minut. Chvíli počkejte.
- Podívejte se, jestli není zapnutý filtr. Panel to píše pod polem hledání.
- Zkontrolujte volbu **Včetně podsložek** v nabídce se šipkami.
- Pokud je v Nastavení > Složky vypnuté automatické hledání, použijte **Hledat nové obrázky**.
- Soubory SVG, ICO a ICNS se ukazují jen na Macu, když je v Nastavení > Složky zapnuté **Zobrazovat vektorové obrázky a ikony**.

## Složka je šedá

Její disk nebo síťový disk není připojený. Aplikace si obrázky, hvězdičky i alba pamatuje a ukáže je, až se disk vrátí.

## Obrázek má špatné datum

Když soubor nemá datum z fotoaparátu, aplikace použije datum souboru. V podrobnostech pak stojí Datum souboru.

## Nelze přečíst

Soubor je poškozený nebo v neznámém formátu. Seznam formátů je na stránce [Soubory a koš](files.md).

## Video se nepřehraje

Mac neumí přehrát každý druh videa. Klikněte na něj pravým tlačítkem, zvolte **Otevřít v jiné aplikaci** a zkuste jiný přehrávač.

## Kde je knihovna

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Tuto složku si zálohujte, ať o hvězdičky a alba nepřijdete. Soubor `albums.json` v ní je má jako čitelný text. Vedle něj leží kopie z posledních deseti dnů, kdy se něco změnilo: `albums-<datum>.json`.

## Místo na disku a odebrání aplikace

Na Macu ukazuje Nastavení > Úložiště, kolik místa zabírají náhledy a knihovna. Jsou jen na disku vašeho Macu. Aplikace si náhledy připravuje předem, jakmile přečte složky, abyste na ně potom nečekali. Přednost mají obrázky, na které se díváte, a v režimu nízké spotřeby příprava počká. **Největší velikost mezipaměti** určuje, kolik nejvýš zaberou, od 500 MB do 20 GB. Výchozí jsou 2 GB a do 1 GB se vejde asi 10 000 náhledů. **Smazat** odstraní náhledy a aplikace si je vytvoří znovu, až budou potřeba.

**Odebrat Bamboo Pictures…** na stejném místě smaže náhledy a nastavení a knihovnu i aplikaci přesune do koše. Když aplikaci do koše jen přetáhnete, její data na disku zůstanou. Vaše obrázky a soubory `.bamboo` s úpravami zůstanou v obou případech. macOS si nechá jednu malou prázdnou složku v `~/Library/Containers`, o vašich obrázcích v ní nic není.
