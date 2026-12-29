# Problemi e risposte

## Manca una nuova immagine

- Una cartella di rete viene riletta ogni cinque minuti. Aspetta un po’.
- Controlla se c’è un filtro attivo. Il pannello lo indica sotto il campo di ricerca.
- Controlla **Includi sottocartelle** nel menu con le frecce.
- Se la ricerca automatica è disattivata in Impostazioni > Cartelle, usa **Cerca nuove immagini**.

## Una cartella è grigia

Il suo disco o disco di rete non è collegato. L’app conserva immagini, stelle e album e li mostra di nuovo quando torna.

## Un’immagine ha una data sbagliata

Se un file non ha una data della fotocamera, l’app usa la data del file. Nei dettagli compare allora «Data del file».

## Non leggibile

Il file è danneggiato o in un formato che l’app non conosce. I formati sono in [File e cestino](files.md).

## Dove si trova la libreria

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Fai una copia di questa cartella per conservare stelle e album. Il file `albums.json` li contiene come testo leggibile. Accanto ci sono le copie degli ultimi dieci giorni con modifiche: `albums-<data>.json`.
