# Problemi e risposte

## Manca una nuova immagine

- Una cartella di rete viene riletta ogni cinque minuti. Aspetta un po’.
- Controlla se c’è un filtro attivo. Il pannello lo indica sotto il campo di ricerca.
- Controlla **Includi sottocartelle** nel menu con le frecce.
- Se la ricerca automatica è disattivata in Impostazioni > Cartelle, usa **Cerca nuove immagini**.
- I file SVG, ICO e ICNS compaiono solo sul Mac, con **Mostra immagini vettoriali e icone** attivo in Impostazioni > Cartelle.

## Una cartella è grigia

Il suo disco o disco di rete non è collegato. L’app conserva immagini, stelle e album e li mostra di nuovo quando torna.

## Un’immagine ha una data sbagliata

Se un file non ha una data della fotocamera, l’app usa la data del file. Nei dettagli compare allora «Data del file».

## Non leggibile

Il file è danneggiato o in un formato che l’app non conosce. I formati sono in [File e cestino](files.md).

## Un video non viene riprodotto

Il Mac non riproduce ogni tipo di video. Fai clic destro sul video, scegli **Apri in un’altra app** e prova un altro lettore.

## Dove si trova la libreria

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Fai una copia di questa cartella per conservare stelle e album. Il file `albums.json` li contiene come testo leggibile. Accanto ci sono le copie degli ultimi dieci giorni con modifiche: `albums-<data>.json`.

## Spazio sul disco e rimozione dell’app

Sul Mac, Impostazioni > Archiviazione mostra quanto occupano le miniature e la libreria. Si trovano solo sul disco del tuo Mac. L’app prepara le miniature in anticipo, appena ha letto le cartelle, così dopo non devi aspettarle. Le immagini che guardi hanno la precedenza e in modalità risparmio energetico l’app aspetta. **Dimensione massima della cache** stabilisce quanto possono occupare, da 500 MB a 20 GB. Il valore iniziale è 2 GB, e 1 GB contiene circa 10.000 miniature. **Elimina** cancella le miniature e l’app le crea di nuovo quando servono.

**Rimuovi Bamboo Pictures…** nello stesso posto cancella le miniature e le impostazioni e sposta la libreria e l’app nel Cestino. Se trascini soltanto l’app nel Cestino, i suoi dati restano sul disco. Le tue immagini e i file `.bamboo` con le modifiche restano in entrambi i casi. macOS conserva una piccola cartella vuota in `~/Library/Containers`, senza nulla sulle tue immagini.
