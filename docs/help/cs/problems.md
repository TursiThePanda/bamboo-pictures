# Problémy a odpovědi

## Chybí nový obrázek

- Síťová složka se čte každých pět minut. Chvíli počkejte.
- Podívejte se, jestli není zapnutý filtr. Panel to píše pod polem hledání.
- Zkontrolujte volbu **Včetně podsložek** v nabídce se šipkami.
- Pokud je v Nastavení > Složky vypnuté automatické hledání, použijte **Hledat nové obrázky**.

## Složka je šedá

Její disk nebo síťový disk není připojený. Aplikace si obrázky, hvězdičky i alba pamatuje a ukáže je, až se disk vrátí.

## Obrázek má špatné datum

Když soubor nemá datum z fotoaparátu, aplikace použije datum souboru. V podrobnostech pak stojí Datum souboru.

## Nelze přečíst

Soubor je poškozený nebo v neznámém formátu. Seznam formátů je na stránce [Soubory a koš](files.md).

## Kde je knihovna

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Tuto složku si zálohujte, ať o hvězdičky a alba nepřijdete. Soubor `albums.json` v ní je má jako čitelný text. Vedle něj leží kopie z posledních deseti dnů, kdy se něco změnilo: `albums-<datum>.json`.
