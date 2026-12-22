# Audyt — 22 grudnia 2026

Przedmiot: paczka serwer MCP w stanie sprzed poprawek.
Metoda: lektura całego kodu, a potem próby wykonaniem — prawdziwe `sudo` i prawdziwy
`/etc/sudoers.d` w jednorazowym kontenerze, serwer PHP na pętli zwrotnej, atrapa wykonawcy
w testach HTTP. Nic nie dotykało serwera `serwer produkcyjny`.

Wniosek: warstwa OAuth jest zrobiona dobrze i przeszła wszystkie 29 prób bez poprawek.
Wszystko, co było zepsute, leżało poniżej — w uprawnieniach, w skrypcie wykonawcy
i w pliku, który został po poprzedniej wersji.

## Blokujące

**1. Trzy czwarte stron nie dawało się odczytać.**
`Runas_Alias STRONY_ZAPIS` wymieniał konta z listy zapisu, a jedyna reguła brzmiała
`mcp ALL=(STRONY_ZAPIS) NOPASSWD: MCP_AKCJA`. Tymczasem `narzedzia.php` woła
`sudo -n -u <konto strony>` przy **każdej** akcji, także przy odczycie. Dla pozostałych
pozostałych kont sudo odpowiadało `sudo: a password is required`, kod 1, a użytkownik
dostawał „Polecenie zakończyło się kodem 1". README obiecywał odczyt na wszystkich
wszystkich stronach.

Potwierdzone: `sudo -n -u przyklad-blog /usr/local/libexec/mcp-akcja status …`
→ odmowa.

Poprawka: drugi `Runas_Alias STRONY_ODCZYT` z wszystkimi kontami i `Cmnd_Alias MCP_ODCZYT`
dopasowujący nazwę akcji, więc odczyt wszędzie, zapis dalej tylko na kontach z listy zapisu.
Rozdział „dwa pliki trzeba ruszyć, żeby otworzyć stronę na wdrożenia" zostaje nienaruszony.

**2. Wykonawca pracował na katalogu bieżącym procesu PHP, nie na katalogu strony.**

```bash
APP=$(dirname "$(find "$HOME/apps" -maxdepth 3 -name artisan -print -quit 2>/dev/null || true)" …)
[ -d "${APP:-}" ] || APP="$HOME/htdocs/$DOMENA"
```

Gdy `find` nic nie znalazł, `dirname ""` zwraca `.`, a `[ -d . ]` jest prawdą — więc
awaryjne `$HOME/htdocs/$DOMENA` nie uruchamiało się **nigdy**. Dotyczyło to dziesięciu
stron z wszystkich (`rodzaj` `php` i `wordpress`). `status` pokazywał cudzy katalog,
`logi laravel` szukały w `./storage/logs`, a `wdroz` sprawdzał `./deploy/wdroz.sh`.

Potwierdzone: uruchomienie z katalogu zawierającego repozytorium git dało
`Katalog: .` oraz linię `Git:` opisującą **ten** katalog, nie stronę.

**3. Przy stronie laravelowej domena była ignorowana.**
`find … -name artisan -print -quit` brał pierwszą napotkaną aplikację, bez związku
z tym, o którą stronę pytano. Konto z dwiema aplikacjami wdrażało losową.

Poprawka do 2 i 3: katalog ustalany po kolei — nazwany domeną, potem jedyna aplikacja
Laravela na koncie, potem `htdocs/<domena>`. Przy dwóch kandydatach i braku katalogu
nazwanego domeną akcja się nie wykonuje i mówi dlaczego. Sprawdzone na sześciu układach kont.

## Poważne

**4. `serwer/mcp.php` — żywa pozostałość po poprzedniej wersji.**
Plik nie był przez nic dołączany, ale leżał w katalogu, który jest katalogiem strony,
więc nginx serwował go wprost pod `/mcp.php`. Była to pełna, starsza (0.1.0) kopia
serwera MCP: bez OAuth, z samym tokenem osobistym — i z działającym `tools/call`.

Potwierdzone: `POST /mcp.php` z tokenem osobistym zwróciło
`SUDO runas=przyklad-sklep … [wdroz] [sklep.przyklad.pl] [prod-1]`.

Poprawka: plik usunięty.

**5. Ekran zgody nie pokazywał, komu oddaje się dostęp.**
`/register` jest otwarty (tego wymagają klienci MCP), a ekran zgody wyświetlał wyłącznie
`client_name` — pole, które wpisuje proszący. Wystarczyło zarejestrować klienta nazwanego
„Panel oficjalny" z własnym `redirect_uri` i podesłać link do
prawdziwego `mcp.sklep.przyklad.pl/authorize`. Token osobisty zostawał na serwerze, ale żeton
dostępu (godzina) i odświeżenia (trzydzieści dni), z prawem do wdrożeń na produkcyjnych stronach z włączonym zapisem, trafiał pod cudzy adres.

Poprawka: ekran pokazuje adres powrotu, mówi wprost, że w grze są wdrożenia, i ostrzega,
że nazwa pochodzi od proszącego. Nazwa przycięta do 120 znaków.

**6. Dziennik mógł milczeć, a sudo nie logowało wcale.**
`@file_put_contents` bez sprawdzenia wyniku: brak katalogu `~/logs` i wpisy przepadały
bez znaku. Do tego `Defaults:mcp !syslog` w sudoers wyłączał jedyny ślad,
którego konto `mcp` nie może skasować. Dla kancelarii to zły domyślny układ.

Poprawka: `!syslog` usunięty; dziennik zakłada katalog, zapisuje adres IP, a gdy wpis
nie przechodzi — akcja **nie** jest wykonywana. Sprawdzone: wykonawca nie został wywołany.

**7. Dowolna nazwa narzędzia docierała do programu uprzywilejowanego.**
`wykonaj_narzedzie()` nie miała listy nazw. `{"name":"rm"}` kończyło się wywołaniem
`sudo … mcp-akcja rm <domena>`; zatrzymywała to dopiero gałąź `*)` w `mcp-akcja`.
Nazwa spoza `AKCJE_ZAPISU` była przy tym traktowana jak odczyt, więc omijała sprawdzenie
`'zapis'` — każda akcja dopisana kiedyś do wykonawcy stawałaby się od razu wywoływalna
z sieci na wszystkich wszystkich stronach.

Poprawka: lista `NARZEDZIA` sprawdzana przed złożeniem polecenia.

**8. Token osobisty jako bezterminowy klucz API.**
Działa wprost jako `Authorization: Bearer`, bez wygaśnięcia, bez rotacji, bez możliwości
unieważnienia jednej sesji. Zostawione, bo README się na tym opiera przy sprawdzaniu
curlem, ale przełącznikiem: `'token_osobisty_jako_bearer' => false` zamyka tę drogę.

## Średnie

**9. `purge` czyścił cały serwer.** `clpctl varnish-cache:purge --purge=all` nie patrzył
na domenę, mimo że narzędzie jest per strona, a jako konto strony `clpctl`
najprawdopodobniej i tak odmawiał. Zastąpione żądaniem `PURGE` do Varnisha na
`127.0.0.1:6081` z nagłówkiem `Host`. Nie dało się tego potwierdzić bez Varnisha —
jedyna rzecz z tej listy, która wymaga sprawdzenia na serwerze.

**10. Wdrożenie bez ogranicznika czasu.** PHP-FPM i nginx utną połączenie, a proces
wdrożeniowy zostanie sierotą — operator nie wie, czy wdrożenie doszło do skutku.
Dodany `timeout` (900 s, `MCP_LIMIT_WDROZENIA`). `fastcgi_read_timeout` w nginx
trzeba ustawić pod najdłuższe realne wdrożenie.

**11. `/register` bez żadnego ograniczenia.** Dowolny przechodzień zapisywał bazę SQLite
bez limitu liczby i długości. Dodany limit 20 rejestracji na godzinę, 10 adresów powrotu,
512 znaków na adres, 120 na nazwę.

**12. Zakresy z opisu narzędzi nieegzekwowane w PHP.** `linie: 99999` i `linie: -5`
przechodziły do wykonawcy; ratował to dopiero on. Teraz przycinane w PHP.

**13. Tablica w argumencie zamieniała się po cichu w napis `"Array"`.** Kolejność
sprawdzeń odwrócona; `tag` innego typu niż napis odrzucany wprost.

**14. Baza SQLite bez jawnych praw** — teraz `0600` przy zakładaniu.

**15. Błąd PHP wychodził na zewnątrz.** Dodany `set_exception_handler`: na zewnątrz
komunikat ogólny, szczegóły do logu błędów serwera.

**16. `status` sklejał wynik** — przy braku odpowiedzi wypisywał `000brak odpowiedzi`.

## Zostawione świadomie

- **Brak zakresów OAuth.** Każdy żeton może wszystko, co może jego właściciel; nie ma
  żetonu tylko do odczytu. Sensowne do dołożenia, ale to zmiana projektu, nie poprawka błędu.
- **Brak wykrywania ponownego użycia żetonu odświeżenia** (unieważnienia całej rodziny
  po replayu, RFC 9700). Przy jednym użytkowniku i rotacji ryzyko jest małe.
- **`umask 077` w wykonawcy** przechodzi na `deploy/wdroz.sh`. Na CloudPanelu nginx
  i PHP-FPM chodzą jako to samo konto strony, więc to nie przeszkadza — ale gdyby
  wdrożenie tworzyło pliki dla innego procesu, trzeba to poluzować.
- **`response_type` nie jest sprawdzany** — metadane deklarują tylko `code`, serwer i tak
  wydaje wyłącznie kod.

## Czego nie dało się sprawdzić stąd

Wszystkiego, co wymaga samego serwera: czy PHP-FPM dostaje nagłówek `Authorization`,
czy Varnish przyjmuje `PURGE`, jak zachowują się prawdziwe `deploy/wdroz.sh`, czy
`clpctl` jest osiągalny z konta strony i czy wdrożenie mieści się w limitach nginx.
