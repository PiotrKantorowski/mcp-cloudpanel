# Serwer MCP do obsługi własnego serwera WWW

Stan stron, logi, crony, wdrożenia i wycofania — z poziomu rozmowy w Claude albo ChatGPT,
z telefonu, bez terminala. Jeden katalog plików PHP, bez frameworka i bez zależności:
im mniej kodu ma prawo uruchamiać polecenia na produkcji, tym lepiej.

Pisane pod [CloudPanel](https://www.cloudpanel.io/) (każda strona na własnym koncie
systemowym, PHP-FPM, nginx), ale układ „serwer MCP na osobnym koncie + jeden program
uruchamiany przez `sudo`" przeniesie się wszędzie, gdzie strony są rozdzielone na konta.

Licencja MIT. Zero danych konkretnego wdrożenia w repozytorium — mapa stron i reguły
`sudo` powstają z plików `.przyklad`.

## Zasada działania

Serwer MCP **nie ma uprawnień do niczego sam z siebie**. Potrafi uruchomić jeden program,
`/usr/local/libexec/mcp-akcja`, i tylko jako konta stron wymienione w `/etc/sudoers.d/mcp`.
Ten program sprawdza, czy akcja jest na sztywnej liście. Żadnego roota, żadnej powłoki,
żadnego polecenia spoza listy.

Sudoers rozdziela dwa poziomy:

- `STRONY_ODCZYT` — wszystkie konta, ale wyłącznie akcje `status`, `logi`, `crony`
  (dopuszcza je `Cmnd_Alias MCP_ODCZYT`, dopasowujący nazwę akcji).
- `STRONY_ZAPIS` — pełny zestaw akcji, tylko wybrane konta.

Zapis (`wdroz`, `cofnij`, `purge`, `przygotuj_paczke`, `oznacz`) wymaga `'zapis' => true` w `serwer/konfiguracja.php`
**i** obecności konta w `Runas_Alias STRONY_ZAPIS`. Jedno bez drugiego nie wystarcza —
to celowe: żeby otworzyć stronę na wdrożenia, trzeba ruszyć dwa pliki, w tym jeden
wymagający roota.

Nazwa narzędzia jest sprawdzana na liście jeszcze w PHP, zanim powstanie wywołanie `sudo`.
Akcja dopisana kiedyś do `mcp-akcja` nie staje się przez to sama z siebie wywoływalna z sieci.

Każde wywołanie, także odrzucone, trafia do dziennika wraz z adresem IP. Jeśli wpisu
**nie** da się zapisać, serwer odmawia wykonania akcji zamiast działać bez śladu.
Wpisy `sudo` zostają w syslogu — to jedyny ślad, którego konto serwera MCP nie skasuje.

## Narzędzia

| narzędzie | poziom | co robi |
|---|---|---|
| `strony`  | odczyt | lista stron: konto, wersja PHP, rodzaj aplikacji, czy wolno wdrażać |
| `status`  | odczyt | wdrożona wersja z `RELEASE`, kod HTTP sprawdzony lokalnie z pominięciem CDN, zajętość dysku |
| `logi`    | odczyt | ostatnie wiersze logu: `laravel`, `nginx`, `php`, `wdrozenia` |
| `crony`   | odczyt | zadania z `/etc/cron.d/<konto>` |
| `wdroz`   | zapis  | uruchamia `deploy/wdroz.sh` dla zatwierdzonego tagu `prod-*` |
| `cofnij`  | zapis  | `deploy/wdroz.sh --cofnij` |
| `purge`   | zapis  | `PURGE` do Varnisha na `127.0.0.1:6081` dla tej jednej strony |
| `bateria` | odczyt | bramka jakości (`tools/bateria.py`) w kopii roboczej: werdykt, liczby, ścieżka logu |
| `podglad_wdrozenia` | odczyt | co zmieniłby tag: pliki, migracje, `.env.example`, rozmiar |
| `przygotuj_paczke`  | zapis  | budowa paczki tagu do katalogu tymczasowego, bez podmiany aplikacji |
| `oznacz`  | zapis  | zakłada tag `prod-*` na wskazanym commicie z `main` i wysyła go do repozytorium |

Wdrożeniami zajmuje się `deploy/wdroz.sh` po stronie aplikacji — ten serwer go tylko
uruchamia. WordPressów tak się nie wdraża; aktualizuje się je z panelu WordPressa.

### Przed wdrożeniem: `bateria`, `podglad_wdrozenia`, `przygotuj_paczke`

Trzy narzędzia domykają drogę od scalenia do wdrożenia tak, żeby agent mógł przejść ją
sam aż do ostatniego kroku, a człowiek zatwierdzał to, co już jest sprawdzone i opisane.
Bramką akceptacji pozostaje tag `prod-*`: żadne z nich nie wdraża i żadne nie przyjmuje
zwykłej gałęzi.

Podział na poziomy nie jest tu kosmetyczny. `bateria` i `podglad_wdrozenia` **nie**
wymagają prawa zapisu — gdyby wymagały, narzędzie przygotowawcze potrzebowałoby dokładnie
tych samych uprawnień co wdrożenie i nie dawałoby nic nowego. `przygotuj_paczke` wymaga
zapisu, bo buduje z manifestów wskazanego tagu, a `composer` i `npm` uruchamiają skrypty
cyklu życia z tych manifestów: to wykonanie cudzego kodu na koncie strony.

Wszystkie trzy działają tylko na aplikacjach Laravela (`'rodzaj' => 'laravel'`).

#### Kopia robocza

`bateria` i `podglad_wdrozenia` potrzebują repozytorium gita, a produkcja go nie ma —
powstaje z `git archive`, więc w `$APP` nie ma `.git`. Uruchamianie zestawu testów
w działającej aplikacji byłoby zresztą samo w sobie złe: pisze do `storage/`
i przestawia bufory.

Dlatego jest osobna kopia robocza, zakładana raz, ręcznie, na koncie strony:

```bash
git clone <repozytorium> ~/warsztat/<domena>
cd ~/warsztat/<domena> && composer install
```

Ścieżka jest jedna i nie jest zgadywana. Gdy katalogu nie ma, narzędzie mówi wprost,
co założyć, zamiast sięgnąć po pierwszy lepszy katalog z plikiem `artisan`.
Inna lokalizacja: `MCP_WARSZTAT`.

#### `bateria`

Uruchamia `tools/bateria.py` z kopii roboczej na PHP 8.4 (`php84`, `php8.4`, `php` —
pierwszy, który naprawdę zgłasza 8.4; inna wersja to odmowa, bo czerwony wynik z powodu
składni jest gorszy niż brak wyniku). Werdykt czyta z `*.summary.json` zapisanego przez
samą baterię, a nie wylicza go po raz drugi — dwa miejsca liczące to samo to dwa miejsca,
które mogą się rozjechać. Zasady werdyktu: `docs/CI.md` w repozytorium aplikacji
(kod 0, `result passed`, ten sam HEAD przed i po, czyste drzewo).

Liczba testów pominiętych jest wypisywana **zawsze**, także gdy wynosi zero, a przy
niezerowej dochodzi zdanie, że zielony werdykt tych przypadków nie poświadcza. Pominięte
to zwykle testy wymagające MariaDB. Przemilczenie tej liczby zamieniałoby „nie sprawdzono"
w „sprawdzono i działa". Bateria obejmuje PHP; testy JavaScript, `composer audit`
i `npm audit` zostają poza nią.

Limit czasu: `MCP_LIMIT_BATERII` (domyślnie 2700 s).

#### `podglad_wdrozenia`

Sam odczyt — nie dotyka ani `$APP`, ani bazy. Odświeża same tagi (`git fetch --tags`),
bez zmiany gałęzi i bez ruszania drzewa roboczego; bez tego tag utworzony przed chwilą
byłby niewidoczny i podgląd kłamałby, że go nie ma.

Punktem odniesienia jest SHA z `$APP/RELEASE`. Pokazuje pliki do zmiany, nowe migracje,
różnicę w `.env.example` i rozmiar źródeł wraz z informacją, czy zmienił się
`composer.lock` (to decyduje, czy `vendor` musi jechać na serwer) i `package-lock.json`.

Migracje wylicza z różnicy plików, nie z `migrate:status`: status mówi o kodzie, który
działa **teraz**, i nic nie wie o migracjach leżących w tagu.

Tag pominięty znaczy „najnowszy `prod-*`" — po dacie, a przy równej dacie wygrywa wyższy
numer. Obu kluczy trzeba naraz: sortowanie alfabetyczne stawia `prod-10` przed `prod-9`,
a sama data nie wystarcza, bo tag lekki (`git tag` bez `-a`) dziedziczy datę commitu
i kilka tagów na jednym commicie ma datę identyczną.

#### `przygotuj_paczke`

Buduje **obok** działającej aplikacji, do `~/paczki/<domena>/<tag>-<stempel>` — dokładnie tam,
gdzie szuka jej `deploy/wdroz.sh`. Do paczki trafia też `.commit` z SHA wydania; bez niego
`wdroz.sh` odmawia, bo nie miałby czego wpisać do `$APP/RELEASE`. `node_modules` są kasowane
po zbudowaniu front-endu — na produkcji nie mają po co być.

Kroki:
`git archive` tagu, `composer install --no-dev --optimize-autoloader`,
`php artisan filament:assets`, a przy obecnym `package.json` także `npm ci`
i `npm run build`. Zwraca ścieżkę, `*.tgz`, plik `*.sha256` ze wszystkimi plikami
i sumę samej paczki. `node_modules` zostaje w katalogu budowy, ale do sum ani do paczki
nie wchodzi.

Nic z tego katalogu nie trafia do `$APP`. Podmiany dokonuje dopiero `wdroz`, po
zatwierdzeniu przez człowieka. Nieudany krok zostawia katalog do obejrzenia i mówi wprost,
że paczka nie jest gotowa. Limit czasu: `MCP_LIMIT_BUDOWY` (domyślnie 1800 s).

### Zatwierdzenie z telefonu: `oznacz`

Tag `prod-*` jest zgodą człowieka na wydanie. `oznacz` pozwala wystawić go z rozmowy, bez terminala
i bez strony GitHuba. Zgoda pozostaje osobnym krokiem: narzędzie niczego nie wdraża.

Trzeba wiedzieć, co się przez to zmienia. Dotąd serwer MCP nie umiał sam wystawić zgody, więc
bez człowieka na GitHubie nie dało się niczego wydać. Z `oznacz` pilnuje tego już tylko
potwierdzenie wywołania w kliencie, dlatego nie ustawiaj temu narzędziu „zawsze zezwalaj".

Wymaga numeru PR i potwierdzenia `zgoda_wlasciciela: true`. Adnotacja tagu zapisuje numer PR, pełny SHA, inne PR,
które wchodzą razem z nim, oraz zgodę z datą. Serwer nie wie, co padło w rozmowie: zapisuje oświadczenie wywołującego,
a osobę pokazuje dziennik.

Narzędzie odmawia, gdy:

- brakuje numeru PR albo potwierdzenia zgody,
- wskazany PR nie wchodzi w skład wydania (sprawdza opisy scaleń od działającej wersji do podanego commitu),
- zamiast SHA dostaje nazwę gałęzi (gałąź mogła się przesunąć od chwili zgody),
- commitu nie ma na `main` (inna gałąź: `MCP_GALAZ_WYDAN`),
- commit jest starszy niż działająca wersja z `RELEASE`,
- tag o tej nazwie już istnieje; tagów nie przesuwa i nie nadpisuje,
- nie da się pobrać zmian z repozytorium.

Commit, który ma już tag `prod-*`, nie dostaje drugiego. Bez podanej nazwy powstaje
`prod-RRRRMMDD-N` z kolejnym wolnym numerem.

Wymaga kopii roboczej (wyżej), której `origin` **przyjmuje zapis**. Na GitHubie to osobny klucz
wdrożeniowy (Settings → Deploy keys → Allow write access) założony na koncie strony. Taki klucz
może wysyłać nie tylko tagi, ale i gałęzie, a leży na koncie, na którym działa aplikacja. Przed
jego dodaniem włącz ochronę gałęzi `main`; w prywatnym repozytorium wymaga to płatnego planu GitHuba.

#### Podłączenie strony jednym skryptem

Po scaleniu i `instalacja/aktualizuj.sh`, na serwerze, z konta administracyjnego:

```bash
instalacja/podlacz-strone.sh <konto-mcp> <konto-strony> <domena> <właściciel/repozytorium>
```

Zakłada klucz i kopię roboczą, a na końcu sprawdza, czy `sudo` przepuści `wdroz`. Przy pierwszym
uruchomieniu wypisuje klucz do dodania na GitHubie i kończy; po dodaniu uruchom go ponownie.
Niczego nie wdraża i nie zmienia `/etc/sudoers.d`: brakujący wpis podaje do wklejenia.

## Aktualizacja

Po `git pull` w `~/apps/serwer-mcp`, z konta serwera MCP (nie jako root):

```bash
instalacja/aktualizuj.sh --sprawdz   # co by się zmieniło
instalacja/aktualizuj.sh
```

Kod PHP działa prosto z katalogu repozytorium, więc `git pull` go aktualizuje. Osobnej
instalacji wymaga tylko `mcp-akcja`, bo leży poza repozytorium i należy do roota; poprzedni
zostaje jako `mcp-akcja~`.

`/etc/sudoers.d/mcp` skrypt **czyta, ale nigdy nie nadpisuje** — `sudoers.przyklad` ma
przykładowe nazwy kont i skopiowany na żywy serwer odciąłby serwer MCP od wszystkich stron.
Brakujące wpisy poziomu ODCZYT skrypt wypisuje gotowe do wklejenia i kończy błędem. Ma to
znaczenie, bo gdy narzędzie jest w `konfiguracja.php`, a nie ma go w sudoers, serwer je
wpuści, a sudo odrzuci — i komunikat nie wskaże przyczyny.

## Instalacja

### 1. Kod (jako konto serwera MCP, dalej `mcp`)

```bash
mkdir -p ~/logs
git clone <adres-repozytorium> ~/apps/serwer-mcp
cp ~/apps/serwer-mcp/serwer/konfiguracja.przyklad.php ~/apps/serwer-mcp/serwer/konfiguracja.php
$EDITOR ~/apps/serwer-mcp/serwer/konfiguracja.php     # mapa stron i ścieżki
rmdir ~/htdocs/mcp.przyklad.pl 2>/dev/null || true
ln -sfn ~/apps/serwer-mcp/serwer ~/htdocs/mcp.przyklad.pl
```

`konfiguracja.php` jest w `.gitignore` — prawdziwa mapa stron zostaje na serwerze.
`~/logs` nie jest formalnością: bez niego serwer odmówi wykonywania akcji.

Wszystko idzie przez `index.php`, więc szablon nginx z `try_files ... /index.php?$args`
wystarcza. Endpoint MCP to `https://mcp.przyklad.pl/mcp`.

Katalog strony wskazuje na `serwer/`, nie na korzeń repozytorium — `.git` zostaje poza
zasięgiem serwera WWW.

### 2. Wykonawca i uprawnienia (z konta mającego `sudo`)

```bash
sudo install -o root -g root -m 755 ~mcp/apps/serwer-mcp/instalacja/mcp-akcja /usr/local/libexec/mcp-akcja
sudo cp ~mcp/apps/serwer-mcp/instalacja/sudoers.przyklad /etc/sudoers.d/mcp
sudo $EDITOR /etc/sudoers.d/mcp          # konta muszą zgadzać się z konfiguracja.php
sudo chown root:root /etc/sudoers.d/mcp && sudo chmod 440 /etc/sudoers.d/mcp
sudo visudo -c                            # musi powiedzieć: parsed OK
sudo -l -U mcp                            # ma pokazać reguły: ODCZYT, LOGI i ZAPIS
```

Właścicielem `mcp-akcja` musi być root, a konto serwera MCP nie może mieć do niego zapisu.
Gdyby mogło go nadpisać, cała reszta zabezpieczeń jest ozdobą.

### 3. Token osobisty

Token osobisty pełni rolę hasła: potwierdzasz nim tożsamość na ekranie zgody OAuth.
Na dysku leży wyłącznie jego skrót SHA-256.

```bash
TOKEN=$(openssl rand -base64 32 | tr -dc A-Za-z0-9 | head -c 40)
php -r '$t=$argv[1]; $p=getenv("HOME")."/tokeny.json";
  $d=is_file($p)?json_decode(file_get_contents($p),true):[];
  $d[hash("sha256",$t)]=$argv[2]; file_put_contents($p,json_encode($d)); chmod($p,0600);' "$TOKEN" "Imię"
echo "$TOKEN"
```

Ostatnia linia wypisuje token **raz**. Zapisz go w menedżerze haseł i wyczyść historię
powłoki. Odebranie dostępu to usunięcie wpisu z `~/tokeny.json`; działa natychmiast, bo
uprawnienia sprawdzają się przy każdym żądaniu, a nie przy logowaniu.

Zamiast powyższego można użyć gotowego skryptu, który robi to samo wraz z kopią pliku
i nadaniem uprawnień:

```bash
instalacja/dodaj-token.sh "Imię" pelne
instalacja/dodaj-token.sh "Imię" wdrozenia sklep.przyklad.pl
instalacja/dodaj-token.sh "Imię" odczyt
```

Tryby: `pelne`, `wdrozenia` (zapis i logi), `logi`, `odczyt`. Trzeci argument zawęża do
wskazanych domen po przecinku; pominięty znaczy wszystkie z konfiguracji.

Gdy token ma w ogóle nie przechodzić przez ręce administratora, ta osoba generuje go
u siebie i przysyła sam skrót SHA-256:

```bash
SKROT=<64 znaki hex> instalacja/dodaj-token.sh "Imię" wdrozenia sklep.przyklad.pl
```

Skrót to jedyne, co i tak trafia na dysk, więc nic się przez to nie traci. Skrypt
odrzuca ciąg, który nie jest 64 znakami szesnastkowymi, i taki, który już w pliku jest.
Jeśli ta osoba przyśle zły skrót, zobaczy przy logowaniu „Ten token nie jest mi znany" —
wtedy wpis się usuwa i powtarza z poprawnym.

Kto ma dziś dostęp i na jakich prawach:

```bash
instalacja/usun-token.sh --lista
instalacja/usun-token.sh "Imię"        # odebranie dostępu
```

Token widać **raz**, przy zakładaniu. Jeśli trafi gdzieś, gdzie trafić nie miał — do
historii powłoki, na czat, do zgłoszenia — wymienia się go przez usunięcie wpisu
i założenie nowego. Samego tokenu nie da się odzyskać ani odczytać z serwera, bo na
dysku leży wyłącznie jego skrót.

#### Co komu wolno

Wpis może być samą nazwą albo tablicą, która zawęża uprawnienia tej osoby:

```json
{
  "<skrót>": "Właścicielka serwera",

  "<skrót>": {
    "opis":   "Wdrożeniowiec sklepu",
    "strony": ["sklep.przyklad.pl"],
    "zapis":  true,
    "logi":   true
  }
}
```

| klucz | znaczenie | brak klucza |
|---|---|---|
| `opis` | nazwa w dzienniku i na ekranie zgody; musi być niepowtarzalna | wpis nie działa |
| `strony` | lista domen, które ta osoba w ogóle widzi | wszystkie z konfiguracji |
| `zapis` | czy wolno jej `wdroz`, `cofnij` i `purge` | nie |
| `logi` | czy wolno jej `logi` | nie |

Uprawnienia osoby **zawężają** konfigurację stron, nigdy jej nie poszerzają. Wdrożenie
wymaga zarówno `'zapis' => true` przy stronie, jak i `"zapis": true` przy osobie.

Sama nazwa, bez tablicy, znaczy tyle co dotąd — pełne prawa w granicach konfiguracji.
Stare pliki tokenów działają bez zmian.

Narzędzie, do którego osoba nie ma ani jednej strony, znika z jej listy. Strona spoza jej
uprawnień odpowiada tak samo jak nieistniejąca, żeby sama odmowa nie zdradzała, że taka
strona na serwerze jest. Pełny przykład: [`instalacja/tokeny.przyklad.json`](instalacja/tokeny.przyklad.json).

### 4. Nagłówek Authorization przez nginx

PHP-FPM bywa, że nie dostaje `Authorization`. Jeśli serwer odpowiada 401 mimo dobrego
tokenu, dołóż do vhosta:

```nginx
fastcgi_param HTTP_AUTHORIZATION $http_authorization;
```

Przy okazji warto podnieść `fastcgi_read_timeout` do najdłuższego realnego wdrożenia.
Sam wykonawca ucina wdrożenie po 900 sekundach (`MCP_LIMIT_WDROZENIA`), żeby nie
zostawiać procesu sierotą.

### 4a. Adresy `/.well-known` (CloudPanel)

Szablon CloudPanelu serwuje `/.well-known` jako pliki, więc wykrywanie OAuth kończy się błędem 404
i klient się nie podłączy. Przed blok `location ~ /.well-known` w vhoście dodaj:

```nginx
location ~ ^/\.well-known/oauth-(authorization-server|protected-resource)(/|$) {
  proxy_pass http://127.0.0.1:8080;
  proxy_set_header Host $host;
}
```

### 5. Próba

```bash
curl -sS -X POST https://mcp.przyklad.pl/mcp \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | head -c 300
```

Ma wypisać listę narzędzi. Narzędzie, z którego żadna strona nie może skorzystać (np. `wdroz` bez stron z zapisem), nie jest pokazywane.

## Jak wygląda logowanie

Serwer jest własnym serwerem OAuth 2.1 — tego wymagają klienci MCP.

1. Klient odpytuje `/.well-known/oauth-protected-resource`, trafia na
   `/.well-known/oauth-authorization-server` i sam się rejestruje przez `/register`.
2. Otwiera Ci `/authorize`. Wpisujesz **token osobisty** — jedyny moment, w którym go podajesz.
3. Klient wymienia kod na żeton: dostęp ważny godzinę, odświeżenie trzydzieści dni, z rotacją.

PKCE z metodą S256 jest wymagane. Adres powrotu musi zgadzać się co do znaku
z zarejestrowanym. Kod autoryzacyjny jest jednorazowy także wtedy, gdy wymiana się nie uda.

Ekran zgody pokazuje adres powrotu. Nazwę programu podaje sam proszący i może wpisać tam
cokolwiek — wiarygodny jest wyłącznie ten adres. `/register` jest otwarty, bo tego wymagają
klienci MCP, ale ograniczony do 20 rejestracji na godzinę.

Token osobisty działa również wprost jako `Authorization: Bearer` — po to, żeby dało się
sprawdzić serwer curlem. To poświadczenie bezterminowe, bez rotacji i bez możliwości
unieważnienia pojedynczej sesji, więc po zakończeniu konfiguracji warto przestawić:

```php
'token_osobisty_jako_bearer' => false,
```

## Dopisanie strony do zapisu

1. `serwer/konfiguracja.php`: `'zapis' => true` przy jej domenie. Można też
   `instalacja/wlacz-zapis.sh <domena>` — robi kopię pliku, sprawdza składnię i cofa
   zmianę, gdyby plik przestał się parsować. Warianty: `... <domena> zapis` i `... <domena> logi`.
   `instalacja/wlacz-zapis.sh --stan` pokazuje tabelę wszystkich stron z ich flagami
   i niczego nie zmienia. Odwrotnie: `bez-zapisu`, `bez-logow`, `bez-niczego`.

   Uwaga na tryb domyślny: `wlacz-zapis.sh <domena>` bez trzeciego argumentu włącza
   **obie** flagi, razem z logami. Jeśli chodzi tylko o wdrożenia, dopisz `zapis`.
2. `/etc/sudoers.d/mcp`: dopisz konto do `Runas_Alias STRONY_ZAPIS`, potem `sudo visudo -c`.
3. Aplikacja musi mieć `deploy/wdroz.sh` — bez niego `wdroz` powie, że strona nie jest podpięta.
4. Osoba, która ma tam wdrażać, potrzebuje `"zapis": true` we własnym wpisie w pliku
   tokenów. Sama flaga przy stronie nie wystarczy — zgoda musi być w obu miejscach.

## Testy

```bash
testy/uruchom.sh
```

Buduje piaskownicę w katalogu tymczasowym: serwer PHP na pętli zwrotnej, atrapa `sudo`
i atrapa wykonawcy, własny plik tokenów. Przechodzi przez pełny przepływ OAuth, protokół
MCP i przypadki brzegowe — 238 prób. Niczego nie instaluje i niczego nie dotyka poza
własnym katalogiem tymczasowym.

Ostatni zestaw (`proba-akcja.sh`) nie korzysta z serwera HTTP: stawia własny `HOME`
z prawdziwym repozytorium gita i atrapą `$APP`, i sprawdza sam skrypt `mcp-akcja` —
bramkę, podgląd i budowę paczki, w tym to, że żadne z nich nie rusza działającej
aplikacji. PHP 8.4 i Composera na maszynie testowej zwykle nie ma, więc ścieżki, które
ich wymagają, dostają atrapę w `PATH`; `bateria.py` też jest atrapą zapisującą gotowe
podsumowanie, bo sprawdzamy czytanie werdyktu, a nie PHPUnit.

### Sprawdzenie działającego wdrożenia

```bash
testy/sprawdz-wdrozenie.sh https://mcp.przyklad.pl [token-osobisty]
```

To co innego niż `uruchom.sh`: odpytuje serwer, który już stoi, i przy każdej usterce
mówi, co z nią zrobić, zamiast podawać sam kod odpowiedzi. Rozpoznaje blokadę WAF-u
(403 od Cloudflare, nie od serwera), nginx gubiący nagłówek `Authorization`, bazę,
której PHP nie może otworzyć, oraz filtrowanie po `User-Agent` — to ostatnie przez
wysłanie tego samego żądania dwa razy, raz jako zwykły klient i raz jako przeglądarka.
Zakłada jedną rejestrację próbną, która kasuje się sama po dobie.

Bez tokenu sprawdza wszystko do granicy uwierzytelnienia. Z tokenem wykonuje też
`initialize` i `tools/list`, czyli dokładnie to, co zrobi klient MCP.

Prób uprawnień (`sudo -l`, odmowy dla kont spoza list) skrypt nie uruchamia, bo wymagają
roota i prawdziwego `/etc/sudoers.d`. Opis w [AUDYT.md](AUDYT.md).

## Za Cloudflare (albo innym WAF-em)

Jeśli domena serwera MCP chodzi przez Cloudflare, sprawdź to zanim zaczniesz szukać
błędu w kodzie. Typowy objaw jest mylący: metadane OAuth odpowiadają poprawnie, bo to
zwykłe GET-y, a `POST /register` wraca z 403 i stroną Cloudflare. Wygląda to jak brak
obsługi rejestracji klientów, choć serwer w ogóle nie dostaje tego żądania.

Rozpoznasz to po nagłówku `Server: cloudflare` przy odpowiedzi 403 i po tym, że w ciele
jest strona „Sorry, you have been blocked" zamiast JSON-a. `testy/sprawdz-wdrozenie.sh`
nazywa ten przypadek wprost.

Przyczynę ustalisz w panelu: **Security → Events**, wyszukaj Ray ID z odpowiedzi.
Wpis pokaże, która usługa i która reguła się dopasowała. Dalej zależy to od wyniku:

| co się dopasowało | co zrobić |
|---|---|
| Custom rule | dopisz host albo ścieżki `/register` i `/token` do wyjątków tej reguły |
| Managed rules | nowa reguła `Skip → All managed rules` zawężona do hosta |
| Bot Fight Mode (Free) | nie da się zwolnić pojedynczego hosta — trzeba wyłączyć albo przejść na Super Bot Fight Mode |

Uwaga na kolejność: akcja `Skip → All managed rules` **nie** pomija Custom rules. Jeśli
zablokowała Cię reguła własna, osobna reguła ze Skipem nic nie da i trzeba edytować tę,
która się dopasowała.

Ścieżki do zwolnienia to komplet: `/mcp`, `/register`, `/token`, `/authorize`
i `/.well-known/`. Pominięcie `/register` i `/token` daje dokładnie ten mylący objaw
opisany wyżej.

### Gdy wyrażenie nie mieści się w limicie znaków

Plan Free daje 4000 znaków na wyrażenie i przy kilkunastu wyjątkach łatwo to przekroczyć.
Nie skracaj tego przez poszerzanie dopasowań — zamiana `starts_with(http.host, "api.")`
na `starts_with(http.host, "api")` mieści się w limicie, ale cicho zwalnia z ochrony
każdy przyszły host zaczynający się od „api".

Zamiast tego użyj składni zbiorów. Łańcuch porównań:

```
http.host eq "a.przyklad.pl" or http.host eq "b.przyklad.pl" or http.host eq "c.przyklad.pl"
```

zapisuje się krócej jako:

```
http.host in {"a.przyklad.pl" "b.przyklad.pl" "c.przyklad.pl"}
```

Oszczędza to około 14 znaków na każdym dokładnym dopasowaniu, czyli ponad 200 znaków
przy szesnastu hostach. Działa tylko dla dopasowań dokładnych — prefiksy nadal wymagają
`starts_with`. Operator wyrażeń regularnych `matches`, który skróciłby i prefiksy, jest
zastrzeżony dla planu Business i wyżej.

## Co wiadomo, że jest do zrobienia

- **`wdroz` i `cofnij` nie mają po drugiej stronie niczego, co by je obsłużyło — dla
  żadnej ze stron kancelarii.** Oba wymagają wykonywalnego `$APP/deploy/wdroz.sh`
  (`wdroz.sh <tag>` i `wdroz.sh --cofnij`). W repozytorium `asystent-lexpilot` takiego
  pliku nie ma: jest `deploy/silnik-pseudonimizacji/wdroz.sh`, ale to co innego — działa
  z komputera przez SSH, przyjmuje `przypnij|sprawdz|wdroz|stan|wycofaj`, dotyczy samego
  silnika pseudonimizacji i nie zna ani tagów `prod-*`, ani `--cofnij`.
  W tym samym repozytorium nie ma też ani jednego tagu `prod-*` (16 tagów, wszystkie
  `archiwum/*`) ani jednego wystąpienia ciągu `prod-` w jakimkolwiek pliku. Produkcję
  opisuje `$APP/RELEASE` w formacie `<pełny SHA> <czas UTC>`, a dziennik wdrożeń
  w `docs/PRODUKCJA-CURRENT.md` notuje kolejne wydania jako `<skrócony SHA>-r<nn>` —
  to numer kolejnego wdrożenia w dzienniku, nie tag gita. Kilkadziesiąt wdrożeń w tym
  dzienniku wykonano ręcznie, procedurą stop → deploy → migrate → restart → verify.
  Ścieżka `wdroz` nigdy nie była więc użyta i dziś kończy się komunikatem
  „nie jest podpięta pod wdrożenia". Obietnica „tag pominięty: najnowszy `prod-*`"
  z opisu narzędzia nie ma w tym serwerze żadnej implementacji — `mcp-akcja` przekazuje
  tag dalej i nic poza tym. Dopóki `deploy/wdroz.sh` nie powstanie, pełną drogę pokrywają
  `bateria`, `podglad_wdrozenia` i `przygotuj_paczke`, a ostatni krok zostaje ręczny.
- **„Composer na serwerze nie działa" (`docs/WDROZENIE.md`) to zła wersja PHP, nie ograniczenie
  serwera — sprawdzone 24.12.2026.** Pod PHP 8.3.6 `composer install --no-dev --dry-run` kończy
  się „Your lock file does not contain a compatible set of packages" z listą pakietów
  wymagających `>=8.4.1`. Composer startuje przez `#!/usr/bin/env php`, czyli
  bierze pierwsze `php` z `PATH`; domyślne na tym serwerze nie jest 8.4 (po to istnieje
  `ustal_php`), a zależności aplikacji wymagają `>=8.4.1`. Ten sam objaw opisuje
  `docs/AUDYT_PR9_2026-10-25.md` po stronie CI - przyczyną było PHP 8.3. `przygotuj_paczke`
  podkłada teraz 8.4 jako `php`. Udowodniona jest przyczyna odmowy pod 8.3, nie powodzenie pod
  8.4 — **na żywym serwerze nic nie było uruchamiane**. Gdyby mimo to zawiodło, dziennik budowy (`<paczka>.budowa.log`) poda powód.
- **`przygotuj_paczke` buduje na koncie strony**, czyli Composer i npm chodzą jako użytkownik
  będący właścicielem żywych plików, `.env` i `storage`. Rozdział „wdroz tylko podmienia pliki"
  jest przez to częściowo pozorny. Docelowo budowanie należy przenieść na osobne konto.
- `przygotuj_paczke` i `bateria` nie były uruchomione na żywym serwerze — testy chodzą
  na atrapach PHP 8.4, Composera i npm, bo maszyny testowej z PHP 8.4 nie było.
  Pierwsze uruchomienie na koncie strony trzeba obejrzeć.
- Brak zakresów OAuth. Uprawnienia są przypisane do osoby w pliku tokenów, nie do
  pojedynczego żetonu: każdy żeton wydany danej osobie może dokładnie tyle, ile ona.
  Nie da się wydać jednemu programowi węższego dostępu niż drugiemu.
- Brak wykrywania ponownego użycia żetonu odświeżenia (RFC 9700).
- `purge` zakłada Varnisha na `127.0.0.1:6081` i nie był sprawdzony na żywym Varnishu.

Historia poprawek i pełna lista ustaleń: [AUDYT.md](AUDYT.md).
