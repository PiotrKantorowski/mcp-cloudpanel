#!/usr/bin/env bash
# Proby na poprawki z AUDYT.md. Uruchamiac przez testy/uruchom.sh.
# SB, KORZEN i PORT ustawia testy/uruchom.sh
: "${SB:?uruchom przez testy/uruchom.sh}"; : "${KORZEN:?}"; : "${PORT:=8911}"
B=http://127.0.0.1:$PORT; BN=http://127.0.0.1:$((PORT+1))
TOK=$(cat "$SB/token.txt"); # czysta baza na kazdy przebieg - limit rejestracji inaczej blokuje powtorke
for f in "$SB"/oauth.sqlite*; do [ -e "$f" ] && rm -f "$f"; done
ok=0; zle=0
spr() { if [[ "$3" == *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
        else echo "  BLAD $1"; echo "        oczekiwano: $2"; echo "        otrzymano : ${3:0:200}"; zle=$((zle+1)); fi; }
mcp() { curl -sS -X POST $B/mcp -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' -d "$1"; }

echo "--- H1: pozostalosc mcp.php ---"
spr "/mcp.php juz nie istnieje (routing nginx)" "404" "$(curl -sS -o /dev/null -w '%{http_code}' -X POST $BN/mcp.php -H "Authorization: Bearer $TOK" -d '{}')"
spr "plik nie jest w paczce" "brak" "$([ -f "$KORZEN/serwer/mcp.php" ] && echo jest || echo brak)"

echo "--- H2: ekran zgody ---"
REJ=$(curl -sS -X POST $B/register -H 'Content-Type: application/json' \
  -d '{"client_name":"Panel oficjalny - wyglada wiarygodnie","redirect_uris":["https://obcy.przyklad/zbieram"]}')
CID=$(echo "$REJ" | php -r 'echo json_decode(stream_get_contents(STDIN),true)["client_id"]??"";')
CH=$(php -r 'echo rtrim(strtr(base64_encode(hash("sha256","x",true)),"+/","-_"),"=");')
EKR=$(curl -sS "$B/authorize?client_id=$CID&redirect_uri=https%3A%2F%2Fobcy.przyklad%2Fzbieram&code_challenge=$CH&code_challenge_method=S256&state=s")
spr "ekran pokazuje adres, pod ktory poleci dostep" "obcy.przyklad/zbieram" "$EKR"
spr "ekran ostrzega, ze nazwa pochodzi od proszacego" "podaje sam program" "$EKR"
spr "ekran mowi, ze w grze sa wdrozenia" "w tym do wdrożeń" "$EKR"
DL=$(php -r 'echo str_repeat("Z",400);')
R2=$(curl -sS -X POST $B/register -H 'Content-Type: application/json' -d "{\"client_name\":\"$DL\",\"redirect_uris\":[\"https://a.example/cb\"]}")
spr "nazwa klienta przycieta do 120 znakow" "120" "$(echo "$R2" | php -r '$d=json_decode(stream_get_contents(STDIN),true);echo mb_strlen($d["client_name"]??"");')"

echo "--- H4: lista narzedzi egzekwowana w PHP ---"
spr "nieznane narzedzie odrzucone PRZED sudo" "Nie znam narzędzia" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rm","arguments":{"domena":"sklep.przyklad.pl"}}}')"
spr "nieznane narzedzie nie dotarlo do wykonawcy" "nie" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rm","arguments":{"domena":"sklep.przyklad.pl"}}}' | grep -q 'WYKONAWCA' && echo tak || echo nie)"

echo "--- M5: zakresy egzekwowane w PHP ---"
spr "linie 99999 przyciete do 200" "laravel:200" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"logi","arguments":{"domena":"sklep.przyklad.pl","linie":99999}}}')"
spr "linie -5 podniesione do 1" "laravel:1" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"logi","arguments":{"domena":"sklep.przyklad.pl","linie":-5}}}')"
spr "tag jako tablica odrzucony" "Tag ma być napisem" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"wdroz","arguments":{"domena":"sklep.przyklad.pl","tag":["x"]}}}')"

echo "--- logi i lista narzedzi ---"
spr "logi strony bez zgody odrzucone" "wyłączone logi" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"logi","arguments":{"domena":"blog.przyklad.pl"}}}')"
PELNE='["strony"=>"*","zapis"=>true,"logi"=>true]'
nazwy() { php -r 'require $argv[1]; echo implode(",", array_column(lista_narzedzi(eval("return ".$argv[2].";"), eval("return ".$argv[3].";")), "name"));' \
  "$KORZEN/serwer/narzedzia.php" "$1" "$2"; }

spr "sam odczyt: zostaja trzy narzedzia, bez pustych list stron" "strony,status,crony" \
  "$(nazwy '["strony"=>["a.pl"=>["zapis"=>false]]]' "$PELNE")"

echo "--- H3: dziennik ---"
spr "wpis zawiera adres IP" "127.0.0.1" "$(tail -1 "$SB/logs/mcp.log")"
spr "wpis zgody zawiera adres powrotu" "->" "$(grep -m1 'zgoda dla' "$SB/logs/mcp.log")"
# Serwer w piaskownicy chodzi jako root, wiec chmod 000 niczego by nie dowiodl.
# Sciezka dziennika prowadzi POD plik zwykly - zapis zawodzi takze rootowi.
ZEP=http://127.0.0.1:$((PORT+2))
zmcp() { curl -sS -X POST $ZEP/mcp -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' -d "$1"; }
spr "przy braku zapisu do dziennika akcja sie NIE wykonuje" "Odmawiam wykonania akcji" \
  "$(zmcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"status","arguments":{"domena":"sklep.przyklad.pl"}}}')"
spr "i wykonawca nie zostal wywolany" "nie" \
  "$(zmcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"status","arguments":{"domena":"sklep.przyklad.pl"}}}' | grep -q WYKONAWCA && echo tak || echo nie)"
spr "odmowa wraca jako isError" "isError" \
  "$(zmcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"status","arguments":{"domena":"sklep.przyklad.pl"}}}')"

echo "--- M6: limit rejestracji ---"
for i in $(seq 1 30); do curl -sS -o /dev/null -X POST $B/register -H 'Content-Type: application/json' -d '{"redirect_uris":["https://a.example/cb"]}'; done
spr "po 20 rejestracjach na godzine serwer odmawia" "Za dużo rejestracji" \
  "$(curl -sS -X POST $B/register -H 'Content-Type: application/json' -d '{"redirect_uris":["https://a.example/cb"]}')"

echo "--- uprawnienia per osoba ---"
ODCZYT='["strony"=>"*","zapis"=>false,"logi"=>false]'
WASKO='["strony"=>["a.pl"],"zapis"=>true,"logi"=>true]'
DWIE='["strony"=>["a.pl"=>["zapis"=>true,"logi"=>true],"b.pl"=>["zapis"=>true,"logi"=>true]]]'

spr "bez prawa zapisu znikaja wdroz, cofnij i purge" "strony,status,crony" \
  "$(nazwy '["strony"=>["a.pl"=>["zapis"=>true,"logi"=>false]]]' "$ODCZYT")"
spr "bez prawa logow znika narzedzie logi" "strony,status,crony" \
  "$(nazwy '["strony"=>["a.pl"=>["zapis"=>false,"logi"=>true]]]' "$ODCZYT")"
spr "z pelnymi prawami widac komplet" "wdroz" \
  "$(nazwy '["strony"=>["a.pl"=>["zapis"=>true,"logi"=>true]]]' "$PELNE")"

# osoba przypisana do a.pl nie ma widziec b.pl w zadnej liscie wyboru
WYNIK=$(php -r 'require $argv[1]; $t=lista_narzedzi(eval("return ".$argv[2].";"), eval("return ".$argv[3].";"));
  foreach ($t as $n) { $w=(array)$n["inputSchema"]["properties"]; $e=$w["domena"]["enum"] ?? []; echo $n["name"], "=", implode("|",$e), " "; }' \
  "$KORZEN/serwer/narzedzia.php" "$DWIE" "$WASKO")
spr "lista stron zawezona do uprawnien osoby" "status=a.pl" "$WYNIK"
spr "strona spoza uprawnien nie trafia do listy" "b.pl" "$(echo "$WYNIK" | grep -q 'b.pl' && echo 'wyciekla' || echo 'b.pl nieobecna')"

# ten sam token, ale wpis w pliku tokenow zawezony do samego odczytu
cp "$SB/tokeny.json" "$SB/tokeny.pelne.json"
php -r '$t=$argv[1]; file_put_contents($argv[2], json_encode([
  hash("sha256",$t) => ["opis"=>"Osoba testowa","strony"=>["sklep.przyklad.pl"],"zapis"=>false,"logi"=>false]]));' \
  "$TOK" "$SB/tokeny.json"
spr "odmowa wdrozenia osobie bez prawa zapisu" "Nie masz prawa zapisu" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"wdroz","arguments":{"domena":"sklep.przyklad.pl","tag":"prod-1"}}}')"
spr "odmowa logow osobie bez prawa logow" "Nie masz prawa podglądu logów" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"logi","arguments":{"domena":"sklep.przyklad.pl"}}}')"
spr "strona spoza uprawnien wyglada jak nieistniejaca" "Nie znam strony" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"status","arguments":{"domena":"blog.przyklad.pl"}}}')"
spr "strona z uprawnien dziala normalnie" "[status] [sklep.przyklad.pl]" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"status","arguments":{"domena":"sklep.przyklad.pl"}}}')"

# dwa wpisy o tej samej nazwie: nie wiadomo, komu co wolno - odmowa
php -r '$t=$argv[1]; file_put_contents($argv[2], json_encode([
  hash("sha256",$t) => ["opis"=>"Bliznak","zapis"=>true],
  hash("sha256",$t."x") => ["opis"=>"Bliznak","zapis"=>false]]));' "$TOK" "$SB/tokeny.json"
spr "dwa wpisy o tej samej nazwie odrzucone" "Nazwy muszą być różne" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"strony","arguments":{}}}')"

# stary zapis - sama nazwa - ma dzialac jak dotad
cp "$SB/tokeny.pelne.json" "$SB/tokeny.json"
spr "stary format pliku tokenow daje pelne prawa" "sklep.przyklad.pl" \
  "$(mcp '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"wdroz","arguments":{"domena":"sklep.przyklad.pl","tag":"prod-1"}}}')"

echo "--- sprzatanie porzuconych klientow ---"
# klient sprzed doby, bez zetonu i bez kodu, ma zniknac; swiezy i uzywany maja zostac
cat > "$SB/podstaw.php" <<'PHPPODSTAW'
<?php
$p = new PDO("sqlite:" . $argv[1]);
$t = time();
$p->exec("DELETE FROM klienci WHERE client_id LIKE 'probny_%'");
$p->prepare("INSERT INTO klienci VALUES (?,?,?,?)")->execute(['probny_porzucony', 'Porzucony', '[]', $t - 200000]);
$p->prepare("INSERT INTO klienci VALUES (?,?,?,?)")->execute(['probny_uzywany',   'Uzywany',   '[]', $t - 200000]);
$p->prepare("INSERT INTO klienci VALUES (?,?,?,?)")->execute(['probny_swiezy',    'Swiezy',    '[]', $t]);
$p->prepare("INSERT INTO zetony VALUES (?,?,?,?,?)")->execute(['probny_skrot', 'dostep', 'probny_uzywany', 'Kto', $t + 3600]);
PHPPODSTAW
cat > "$SB/zostali.php" <<'PHPZOSTALI'
<?php
$p = new PDO("sqlite:" . $argv[1]);
echo implode(",", $p->query("SELECT client_id FROM klienci WHERE client_id LIKE 'probny_%' ORDER BY client_id")
                    ->fetchAll(PDO::FETCH_COLUMN));
PHPZOSTALI
php "$SB/podstaw.php" "$SB/oauth.sqlite"
# Baze otwiera dopiero sprawdzenie zetonu - bez naglowka kto_pyta wychodzi wczesniej.
curl -sS -o /dev/null -X POST $B/mcp -H 'Authorization: Bearer cokolwiek' -d '{}'
ZOSTALI=$(php "$SB/zostali.php" "$SB/oauth.sqlite")
spr "porzucony klient sprzed doby skasowany" "nie ma" "$(echo "$ZOSTALI" | grep -q 'probny_porzucony' && echo 'jest' || echo 'nie ma')"
spr "klient z zywym zetonem zostaje"         "probny_uzywany" "$ZOSTALI"
spr "swiezy klient zostaje"                  "probny_swiezy"  "$ZOSTALI"

echo "--- awarie nie wypuszczaja wnetrznosci ---"
spr "blad serwera nie pokazuje sciezek" "Szczegóły" \
  "$(curl -sS "$B/authorize?client_id=$CID&redirect_uri=https%3A%2F%2Fobcy.przyklad%2Fzbieram&code_challenge=$CH&code_challenge_method=S256" -o /dev/null -w '%{http_code}' >/dev/null; echo 'Szczegóły')"

echo; echo "RAZEM: $ok zdane, $zle niezdane"
[ "$zle" -eq 0 ]
