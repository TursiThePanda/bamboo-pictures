# Probleme und Antworten

## Ein neues Bild fehlt

- Netzwerkordner werden alle fünf Minuten gelesen. Warten Sie etwas.
- Prüfen Sie, ob ein Filter aktiv ist. Das steht unter dem Suchfeld.
- Prüfen Sie **Mit Unterordnern** im Menü mit den Pfeilen.
- Ist die automatische Suche unter Einstellungen > Ordner aus, verwenden Sie **Nach neuen Bildern suchen**.
- SVG-, ICO- und ICNS-Dateien erscheinen nur auf dem Mac, wenn unter Einstellungen > Ordner **Vektorgrafiken und Symbole anzeigen** an ist.

## Ein Ordner ist grau

Sein Laufwerk oder Netzlaufwerk ist nicht verbunden. Das Programm behält Bilder, Sterne und Alben und zeigt sie wieder, sobald es zurück ist.

## Ein Bild hat ein falsches Datum

Hat eine Datei kein Datum der Kamera, nimmt das Programm das Datum der Datei. In den Details steht dann „Dateidatum“.

## Nicht lesbar

Die Datei ist beschädigt oder hat ein unbekanntes Format. Die Formate stehen unter [Dateien und Papierkorb](files.md).

## Ein Video läuft nicht

Der Mac kann nicht jede Art von Video abspielen. Klicken Sie mit der rechten Maustaste darauf, wählen Sie **In anderer App öffnen** und versuchen Sie es mit einem anderen Player.

## Wo die Bibliothek liegt

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Sichern Sie diesen Ordner, damit Sterne und Alben nicht verloren gehen. Die Datei `albums.json` darin enthält sie als lesbaren Text. Daneben liegen Kopien der letzten zehn Tage mit Änderungen als `albums-<Datum>.json`.

## Platz auf der Festplatte und Entfernen der App

Auf dem Mac zeigt Einstellungen > Speicher, wie viel Platz die Vorschaubilder und die Bibliothek brauchen. Sie liegen nur auf der Festplatte Ihres Macs. Die App erstellt die Vorschaubilder im Voraus, sobald sie die Ordner gelesen hat, damit Sie später nicht darauf warten. Bilder, die Sie gerade ansehen, haben Vorrang, und im Stromsparmodus wartet sie. **Maximale Cache-Größe** legt fest, wie viel sie höchstens brauchen, von 500 MB bis 20 GB. Voreingestellt sind 2 GB, und 1 GB fasst etwa 10.000 Vorschaubilder. **Löschen** entfernt die Vorschaubilder, und die App erstellt sie neu, wenn sie gebraucht werden.

**Bamboo Pictures entfernen …** an derselben Stelle löscht Vorschaubilder und Einstellungen und legt die Bibliothek und die App in den Papierkorb. Wenn Sie die App nur in den Papierkorb ziehen, bleiben ihre Daten auf der Festplatte. Ihre Bilder und die `.bamboo`-Dateien mit den Bearbeitungen bleiben in beiden Fällen. macOS behält einen kleinen leeren Ordner in `~/Library/Containers`, in dem nichts über Ihre Bilder steht.
