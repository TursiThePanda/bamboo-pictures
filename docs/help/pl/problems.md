# Problemy i odpowiedzi

## Brakuje nowego obrazu

- Folder sieciowy jest czytany co pięć minut. Poczekaj chwilę.
- Sprawdź, czy nie jest włączony filtr. Panel pokazuje to pod polem wyszukiwania.
- Sprawdź **Z podfolderami** w menu ze strzałkami.
- Jeśli automatyczne szukanie jest wyłączone w Ustawienia > Foldery, użyj **Szukaj nowych obrazów**.

## Folder jest szary

Jego dysk lub dysk sieciowy nie jest podłączony. Aplikacja pamięta obrazy, gwiazdki i albumy i pokaże je, gdy dysk wróci.

## Obraz ma złą datę

Gdy plik nie ma daty z aparatu, aplikacja bierze datę pliku. W szczegółach jest wtedy „Data pliku”.

## Nie można odczytać

Plik jest uszkodzony albo w nieznanym formacie. Formaty są na stronie [Pliki i kosz](files.md).

## Gdzie jest biblioteka

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Rób kopię tego folderu, aby nie stracić gwiazdek i albumów. Plik `albums.json` zawiera je jako czytelny tekst. Obok leżą kopie z ostatnich dziesięciu dni ze zmianami: `albums-<data>.json`.
