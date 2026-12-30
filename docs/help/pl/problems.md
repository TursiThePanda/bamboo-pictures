# Problemy i odpowiedzi

## Brakuje nowego obrazu

- Folder sieciowy jest czytany co pięć minut. Poczekaj chwilę.
- Sprawdź, czy nie jest włączony filtr. Panel pokazuje to pod polem wyszukiwania.
- Sprawdź **Z podfolderami** w menu ze strzałkami.
- Jeśli automatyczne szukanie jest wyłączone w Ustawienia > Foldery, użyj **Szukaj nowych obrazów**.
- Pliki SVG, ICO i ICNS są pokazywane tylko na Macu, gdy w Ustawienia > Foldery włączono **Pokazuj grafiki wektorowe i ikony**.

## Folder jest szary

Jego dysk lub dysk sieciowy nie jest podłączony. Aplikacja pamięta obrazy, gwiazdki i albumy i pokaże je, gdy dysk wróci.

## Obraz ma złą datę

Gdy plik nie ma daty z aparatu, aplikacja bierze datę pliku. W szczegółach jest wtedy „Data pliku”.

## Nie można odczytać

Plik jest uszkodzony albo w nieznanym formacie. Formaty są na stronie [Pliki i kosz](files.md).

## Film się nie odtwarza

Mac nie odtwarza każdego rodzaju filmów. Kliknij film prawym przyciskiem, wybierz **Otwórz w innej aplikacji** i spróbuj innego odtwarzacza.

## Gdzie jest biblioteka

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Rób kopię tego folderu, aby nie stracić gwiazdek i albumów. Plik `albums.json` zawiera je jako czytelny tekst. Obok leżą kopie z ostatnich dziesięciu dni ze zmianami: `albums-<data>.json`.

## Miejsce na dysku i usuwanie aplikacji

Na Macu Ustawienia > Pamięć pokazują, ile miejsca zajmują miniatury i biblioteka. Są tylko na dysku twojego Maca. Aplikacja przygotowuje miniatury z wyprzedzeniem, gdy tylko odczyta foldery, żeby potem nie trzeba było na nie czekać. Pierwszeństwo mają obrazy, które oglądasz, a w trybie niskiego zużycia energii aplikacja czeka. **Maksymalny rozmiar pamięci podręcznej** określa, ile najwyżej zajmą, od 500 MB do 20 GB. Domyślnie jest to 2 GB, a 1 GB mieści około 10 000 miniatur. **Usuń** kasuje miniatury, a aplikacja tworzy je ponownie, gdy są potrzebne.

**Usuń Bamboo Pictures…** w tym samym miejscu kasuje miniatury i ustawienia, a bibliotekę i aplikację przenosi do Kosza. Jeśli tylko przeciągniesz aplikację do Kosza, jej dane zostaną na dysku. Twoje obrazy i pliki `.bamboo` ze zmianami zostają w obu przypadkach. macOS zachowuje jeden mały pusty folder w `~/Library/Containers`, bez żadnych informacji o twoich obrazach.
