# mcp-cloudpanel

Serwer MCP do obsługi własnego serwera WWW z poziomu rozmowy w Claude albo ChatGPT:
stan stron, logi, crony, wdrożenia i wycofania — bez terminala, także z telefonu.

Pisany pod CloudPanel (nginx + PHP-FPM, konto systemowe na stronę), ale poza nazwami
poleceń `clpctl` nie ma w nim nic, czego nie dałoby się przenieść na inny panel.

Stawia się go jako osobną stronę PHP z własnym użytkownikiem systemowym.

## Zasada działania

Serwer MCP **nie ma uprawnień do niczego sam z siebie**. Potrafi uruchomić jeden program,
`/usr/local/libexec/mcp-akcja`, i tylko na kontach stron wymienionych w `/etc/sudoers.d/mcp`.
Ten program sprawdza, czy akcja jest na sztywnej liście. Żadnego roota, żadnej powłoki,
żadnego polecenia spoza listy. 
Odczyt (`strony`, `status`, `logi`, `crony`) obejmuje wszystkie wymienione strony.
Zapis (`wdroz`, `cofnij`, `purge`) tylko te, które mają `'zapis' => true` w `serwer/konfiguracja.php`
**i** których użytkownik jest w `Runas_Alias STRONY_ZAPIS` w sudoers. Jedno bez drugiego nie wystarcza —
to celowe: żeby otworzyć stronę na wdrożenia, trzeba ruszyć dwa pliki, w tym jeden wymagający roota.

Każde wywołanie, także odrzucone, trafia do `/home/mcp/logs/mcp.log`.

## Instalacja

### 1. Kod (jako użytkownik strony MCP)

```bash
ssh -p <port-ssh> mcp@<adres-serwera>
mkdir -p ~/logs
git clone https://github.com/PiotrKantorowski/mcp-cloudpanel ~/apps/serwer-mcp
cp ~/apps/serwer-mcp/serwer/konfiguracja.przyklad.php ~/apps/serwer-mcp/serwer/konfiguracja.php
# opisz w nim swoje strony - konfiguracja.php nie trafia do repozytorium
rmdir ~/htdocs/mcp.przyklad.pl 2>/dev/null || true
ln -sfn ~/apps/serwer-mcp/serwer ~/htdocs/mcp.przyklad.pl
```

Katalog strony w panelu zostaje `mcp.przyklad.pl`. Wszystko idzie przez `index.php`,
więc szablon „Ogólna" z jego `try_files ... /index.php?$args` wystarcza.
Endpoint MCP to `https://mcp.przyklad.pl/mcp`.

### 2. Wykonawca i uprawnienia (jako `<konto-z-sudo>`)

```bash
sudo install -o root -g root -m 755 ~/apps/serwer-mcp/instalacja/mcp-akcja /usr/local/libexec/mcp-akcja
sudo install -o root -g root -m 440 ~/apps/serwer-mcp/instalacja/sudoers-mcp /etc/sudoers.d/mcp
sudo visudo -c        # musi powiedzieć: parsed OK
```

Właścicielem `mcp-akcja` musi być root i `mcp` nie może mieć do niego zapisu.
Gdyby mógł go nadpisać, cała reszta zabezpieczeń jest ozdobą.

### 3. Token osobisty

Token osobisty pełni rolę hasła: potwierdzasz nim tożsamość na ekranie zgody OAuth.
Na dysku leży wyłącznie jego skrót SHA-256.

```bash
# jako mcp
TOKEN=$(openssl rand -base64 32 | tr -dc A-Za-z0-9 | head -c 40)
php -r '$t=$argv[1]; $p=getenv("HOME")."/tokeny.json";
  $d=is_file($p)?json_decode(file_get_contents($p),true):[];
  $d[hash("sha256",$t)]=$argv[2]; file_put_contents($p,json_encode($d)); chmod($p,0600);' "$TOKEN" "Piotr"
echo "$TOKEN"
```

Ostatnia linia wypisuje token **raz**. Zapisz go w menedżerze haseł i wyczyść historię powłoki.
Odebranie dostępu to usunięcie wpisu z `~/tokeny.json`.

### 4. Nagłówek Authorization przez nginx

PHP-FPM bywa, że nie dostaje `Authorization`. Jeśli serwer odpowiada 401 mimo dobrego tokenu,
dołóż do vhosta (konto `<konto-z-sudo>`, panel → Site → Vhost albo `vhost-dodaj.py`):

```nginx
fastcgi_param HTTP_AUTHORIZATION $http_authorization;
```

### 5. Próba

```bash
curl -sS -X POST https://mcp.przyklad.pl/mcp \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | head -c 300
```

Ma wypisać listę siedmiu narzędzi.

## Jak wygląda logowanie

Serwer jest własnym serwerem OAuth 2.1 — tego wymagają klienci MCP.

1. Claude albo ChatGPT odpytuje `/.well-known/oauth-protected-resource`, trafia na
   `/.well-known/oauth-authorization-server` i sam się rejestruje przez `/register`.
2. Otwiera Ci `/authorize`. Wpisujesz **token osobisty** — jedyny moment, w którym go podajesz.
3. Klient wymienia kod na żeton: dostęp ważny godzinę, odświeżenie trzydzieści dni, z rotacją.

PKCE z metodą S256 jest wymagane. Adres powrotu musi zgadzać się co do znaku z zarejestrowanym.
Kod autoryzacyjny jest jednorazowy także wtedy, gdy wymiana się nie uda.

Token osobisty działa również wprost jako `Authorization: Bearer` — wyłącznie po to,
żeby dało się sprawdzić serwer curlem.

## Dopisanie strony do zapisu

1. `serwer/konfiguracja.php`: `'zapis' => true` przy jej domenie.
2. `/etc/sudoers.d/mcp`: dopisz użytkownika do `Runas_Alias STRONY_ZAPIS`, potem `sudo visudo -c`.
3. Aplikacja musi mieć `deploy/wdroz.sh` — bez niego `wdroz` powie, że strona nie jest podpięta.

WordPressów tak się nie wdraża; aktualizuje się je z panelu WordPressa.

## Licencja

Rób z tym, co chcesz.

## Sprawdzone przed wydaniem

Na podstawionym środowisku, atrapami `sudo` i wykonawcy:

| próba | wynik |
|---|---|
| wywołanie bez tokenu | HTTP 401 |
| `initialize` | uzgadnia wersję protokołu podaną przez klienta |
| `tools/list` | siedem narzędzi |
| `wdroz` na stronie z wyłączonym zapisem | odmowa, z wyjaśnieniem |
| `wdroz` na WordPressie | odmowa plus informacja, że WordPressa aktualizuje się inaczej |
| `logi` na tej samej stronie | przechodzi — odczyt jest dla wszystkich |
| tag `prod-x; rm -rf /` | odrzucony przed dotarciem do powłoki |
| nieznana domena | odrzucona |
| wdrożenie zakończone błędem | wraca jako `isError` z treścią, nie jako cisza |
| log | zapisuje każde wywołanie, także odrzucone |

Przepływ OAuth przeszedł osobną próbę od końca do końca: odkrywanie, rejestracja klienta,
odmowa przy złym tokenie, zgoda przy dobrym, zachowanie `state`, odrzucenie podrobionego
weryfikatora PKCE, jednorazowość kodu po nieudanej wymianie, wywołanie narzędzia zdobytym
żetonem, rotacja żetonu odświeżenia, odrzucenie cudzego adresu powrotu.

Czego **nie** sprawdzono: działania na żywym serwerze. Wszystkie próby biegły lokalnie,
z atrapami `sudo` i wykonawcy.
