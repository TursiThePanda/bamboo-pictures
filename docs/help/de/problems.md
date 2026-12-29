# Probleme und Antworten

## Ein neues Bild fehlt

- Netzwerkordner werden alle fünf Minuten gelesen. Warten Sie etwas.
- Prüfen Sie, ob ein Filter aktiv ist. Das steht unter dem Suchfeld.
- Prüfen Sie **Mit Unterordnern** im Menü mit den Pfeilen.
- Ist die automatische Suche unter Einstellungen > Ordner aus, verwenden Sie **Nach neuen Bildern suchen**.

## Ein Ordner ist grau

Sein Laufwerk oder Netzlaufwerk ist nicht verbunden. Das Programm behält Bilder, Sterne und Alben und zeigt sie wieder, sobald es zurück ist.

## Ein Bild hat ein falsches Datum

Hat eine Datei kein Datum der Kamera, nimmt das Programm das Datum der Datei. In den Details steht dann „Dateidatum“.

## Nicht lesbar

Die Datei ist beschädigt oder hat ein unbekanntes Format. Die Formate stehen unter [Dateien und Papierkorb](files.md).

## Wo die Bibliothek liegt

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Sichern Sie diesen Ordner, damit Sterne und Alben nicht verloren gehen. Die Datei `albums.json` darin enthält sie als lesbaren Text. Daneben liegen Kopien der letzten zehn Tage mit Änderungen als `albums-<Datum>.json`.
