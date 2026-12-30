#!/usr/bin/env bash
# Proby warstwy PHP dla narzedzi przedwdrozeniowych: co w ogole dojdzie do sudo i z jakimi
# argumentami. Tego, co robi sam wykonawca, dotyczy testy/proba-akcja.sh.
# SB, KORZEN i PORT ustawia testy/uruchom.sh
: "${SB:?uruchom przez testy/uruchom.sh}"; : "${KORZEN:?}"; : "${PORT:=8911}"
B=http://127.0.0.1:$PORT
TOK=$(cat "$SB/token.txt")
ok=0; zle=0
spr() { if [[ "$3" == *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
        else echo "  BLAD $1"; echo "        oczekiwano: $2"; echo "        otrzymano : ${3:0:300}"; zle=$((zle+1)); fi; }
nie_ma() { if [[ "$3" != *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
        else echo "  BLAD $1"; echo "        nie powinno byc: $2"; zle=$((zle+1)); fi; }
mcp() { curl -sS -X POST $B/mcp -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' -d "$1"; }
wolaj() { mcp "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}"; }
nazwy() { php -r 'require $argv[1]; echo implode(",", array_column(lista_narzedzi(eval("return ".$argv[2].";"), eval("return ".$argv[3].";")), "name"));' \
  "$KORZEN/serwer/narzedzia.php" "$1" "$2"; }

PELNE='["strony"=>"*","zapis"=>true,"logi"=>true]'
ODCZYT='["strony"=>"*","zapis"=>false,"logi"=>false]'
LARAVEL='["strony"=>["a.pl"=>["uzytkownik"=>"u","php"=>"8.4","rodzaj"=>"laravel","zapis"=>true,"logi"=>true]]]'
LARAVEL_RO='["strony"=>["a.pl"=>["uzytkownik"=>"u","php"=>"8.4","rodzaj"=>"laravel","zapis"=>false,"logi"=>false]]]'

echo "--- argumenty docieraja do wykonawcy ---"
spr "bateria wola wykonawce z nazwa i domena" "[bateria] [sklep.przyklad.pl]" \
  "$(wolaj bateria '{"domena":"sklep.przyklad.pl"}')"
spr "bateria nie dostaje zadnego argumentu dodatkowego" "[bateria] [sklep.przyklad.pl] []" \
  "$(wolaj bateria '{"domena":"sklep.przyklad.pl"}')"
spr "podglad przekazuje tag" "[podglad_wdrozenia] [sklep.przyklad.pl] [prod-7]" \
  "$(wolaj podglad_wdrozenia '{"domena":"sklep.przyklad.pl","tag":"prod-7"}')"
spr "podglad bez tagu zostawia puste pole" "[podglad_wdrozenia] [sklep.przyklad.pl] []" \
  "$(wolaj podglad_wdrozenia '{"domena":"sklep.przyklad.pl"}')"
spr "przygotuj_paczke przekazuje tag" "[przygotuj_paczke] [sklep.przyklad.pl] [prod-7]" \
  "$(wolaj przygotuj_paczke '{"domena":"sklep.przyklad.pl","tag":"prod-7"}')"
spr "wszystkie ida jako uzytkownik strony" "SUDO runas=przyklad-sklep" \
  "$(wolaj bateria '{"domena":"sklep.przyklad.pl"}')"

echo "--- tag prod-* nadal jest bramka ---"
for n in podglad_wdrozenia przygotuj_paczke; do
  spr "$n: galaz zamiast tagu odrzucona" "nie wygląda na tag wdrożeniowy" \
    "$(wolaj $n "{\"domena\":\"sklep.przyklad.pl\",\"tag\":\"main\"}")"
  spr "$n: tag z ukosnikiem odrzucony" "nie wygląda na tag wdrożeniowy" \
    "$(wolaj $n "{\"domena\":\"sklep.przyklad.pl\",\"tag\":\"../../etc/passwd\"}")"
  spr "$n: tag jako tablica odrzucony" "Tag ma być napisem" \
    "$(wolaj $n "{\"domena\":\"sklep.przyklad.pl\",\"tag\":[\"x\"]}")"
  spr "$n: odrzucony tag nie dociera do wykonawcy" "nie" \
    "$(wolaj $n "{\"domena\":\"sklep.przyklad.pl\",\"tag\":\"main\"}" | grep -q WYKONAWCA && echo tak || echo nie)"
done

echo "--- podzial uprawnien: agent sprawdza, czlowiek zatwierdza ---"
# Na tym polega cala rzecz: bateria i podglad maja dzialac BEZ prawa zapisu, bo inaczej
# narzedzie przygotowawcze wymagaloby tych samych uprawnien co wdrozenie i nic by nie dawalo.
spr "bez prawa zapisu zostaja bateria i podglad" "bateria,podglad_wdrozenia" \
  "$(nazwy "$LARAVEL" "$ODCZYT")"
# Porownanie calej listy, nie szukanie podciagu: "wdroz" siedzi w srodku "podglad_wdrozenia",
# wiec test na podciag przepuscilby wyciek narzedzia wdrozeniowego do osoby bez prawa zapisu.
spr "bez prawa zapisu lista jest dokladnie taka" "strony,status,crony,bateria,podglad_wdrozenia" \
  "$(nazwy "$LARAVEL" "$ODCZYT")"
spr "z prawem zapisu widac komplet" "przygotuj_paczke" "$(nazwy "$LARAVEL" "$PELNE")"
spr "strona z wylaczonym zapisem: bateria i podglad zostaja" "bateria" \
  "$(nazwy "$LARAVEL_RO" "$PELNE")"
nie_ma "strona z wylaczonym zapisem nie daje przygotuj_paczke" "przygotuj_paczke" \
  "$(nazwy "$LARAVEL_RO" "$PELNE")"

echo "--- przygotuj_paczke traktowane jak akcja zapisu ---"
# Buduje z manifestow wskazanego tagu, a composer i npm uruchamiaja skrypty cyklu zycia.
# To wykonanie obcego kodu na koncie strony, wiec gate ma byc ten sam co przy wdrozeniu.
spr "jest na liscie akcji zapisu" "tak" \
  "$(php -r 'require $argv[1]; echo in_array("przygotuj_paczke", AKCJE_ZAPISU, true) ? "tak" : "nie";' "$KORZEN/serwer/narzedzia.php")"
spr "bateria NIE jest akcja zapisu" "nie" \
  "$(php -r 'require $argv[1]; echo in_array("bateria", AKCJE_ZAPISU, true) ? "tak" : "nie";' "$KORZEN/serwer/narzedzia.php")"
spr "podglad NIE jest akcja zapisu" "nie" \
  "$(php -r 'require $argv[1]; echo in_array("podglad_wdrozenia", AKCJE_ZAPISU, true) ? "tak" : "nie";' "$KORZEN/serwer/narzedzia.php")"

echo "--- oznacz: zgoda na wydanie ---"
SHA=0123456789abcdef0123456789abcdef01234567
Z=',"pr":896,"zgoda_wlasciciela":true'
spr "oznacz przekazuje commit i PR" "[oznacz] [sklep.przyklad.pl] [$SHA:896]" \
  "$(wolaj oznacz "{\"domena\":\"sklep.przyklad.pl\",\"commit\":\"$SHA\"$Z}")"
spr "oznacz przekazuje commit, PR i tag" "[oznacz] [sklep.przyklad.pl] [$SHA:896:prod-7]" \
  "$(wolaj oznacz "{\"domena\":\"sklep.przyklad.pl\",\"commit\":\"$SHA\",\"tag\":\"prod-7\"$Z}")"
for zly in '"main"' '["x"]' "\"$SHA\\n\"" "\"$SHA:prod-1\""; do
  W=$(wolaj oznacz "{\"domena\":\"sklep.przyklad.pl\",\"commit\":$zly$Z}")
  spr "zly commit odrzucony: ${zly:0:12}" "Podaj SHA commitu" "$W"
  nie_ma "i nie dociera do wykonawcy" "WYKONAWCA" "$W"
done
spr "brak commitu odrzucony" "Podaj SHA commitu" "$(wolaj oznacz "{\"domena\":\"sklep.przyklad.pl\"$Z}")"
for zly in '' ',"pr":0' ',"pr":-1' ',"pr":"896"' ',"pr":"896:prod-1"' ',"pr":[896]' ',"pr":99999999'; do
  W=$(wolaj oznacz "{\"domena\":\"sklep.przyklad.pl\",\"commit\":\"$SHA\",\"zgoda_wlasciciela\":true$zly}")
  spr "zly numer PR odrzucony: ${zly:-brak}" "Podaj numer scalonego PR" "$W"
  nie_ma "i nie dociera do wykonawcy" "WYKONAWCA" "$W"
done
for zly in '' ',"zgoda_wlasciciela":false' ',"zgoda_wlasciciela":"true"' ',"zgoda_wlasciciela":1'; do
  W=$(wolaj oznacz "{\"domena\":\"sklep.przyklad.pl\",\"commit\":\"$SHA\",\"pr\":896$zly}")
  spr "bez zgody odmowa: ${zly:-brak}" "Bez wyraźnej zgody właściciela" "$W"
  nie_ma "i nie dociera do wykonawcy" "WYKONAWCA" "$W"
done
spr "tag spoza wzorca odrzucony" "nie wygląda na tag wdrożeniowy" \
  "$(wolaj oznacz "{\"domena\":\"sklep.przyklad.pl\",\"commit\":\"$SHA\",\"tag\":\"v1\"$Z}")"
nie_ma "bez prawa zapisu oznacz jest niewidoczne" "oznacz" "$(nazwy "$LARAVEL" "$ODCZYT")"
nie_ma "strona z wylaczonym zapisem nie daje oznacz" "oznacz" "$(nazwy "$LARAVEL_RO" "$PELNE")"

echo "--- tylko Laravel ---"
spr "na WordPressie bateria odmawia z wyjasnieniem" "działa tylko na aplikacjach Laravela" \
  "$(wolaj bateria '{"domena":"blog.przyklad.pl"}')"
spr "odmowa nazywa rodzaj strony" "a blog.przyklad.pl to wordpress" \
  "$(wolaj bateria '{"domena":"blog.przyklad.pl"}')"
spr "na zwyklym PHP podglad odmawia" "działa tylko na aplikacjach Laravela" \
  "$(wolaj podglad_wdrozenia '{"domena":"wizytowka.przyklad.pl"}')"
spr "odmowa zapada przed wywolaniem wykonawcy" "nie" \
  "$(wolaj bateria '{"domena":"blog.przyklad.pl"}' | grep -q WYKONAWCA && echo tak || echo nie)"

echo "--- opisy nie obiecuja wiecej, niz robia ---"
OPISY=$(php -r 'require $argv[1]; foreach (lista_narzedzi(eval("return ".$argv[2].";"), eval("return ".$argv[3].";")) as $n) echo $n["name"], "|", $n["description"], "\n";' \
  "$KORZEN/serwer/narzedzia.php" "$LARAVEL" "$PELNE")
spr "bateria uprzedza, ze trwa"            "Trwa kilka minut" "$OPISY"
spr "bateria mowi, ze nie wdraza"          "Niczego nie wdraża" "$OPISY"
spr "podglad deklaruje sam odczyt"         "Sam odczyt" "$OPISY"
spr "przygotuj_paczke deklaruje brak podmiany" "Nie podmienia" "$OPISY"

echo "--- jedno zrodlo wzorca tagu ---"
# Rozjechany duplikat wzorca to najcichszy sposob na obejscie bramki akceptacji: schemat
# przepuscilby tag, ktorego walidacja juz nie uznaje, albo odwrotnie. Wzorzec ma byc jeden.
WZORCE=$(grep -c -- "\^prod-" "$KORZEN/serwer/narzedzia.php")
spr "wzorzec prod-* wystepuje w kodzie dokladnie raz" "1" "$WZORCE"
spr "wszystkie schematy z tagiem uzywaja tej samej stalej" "prod-" \
  "$(php -r 'require $argv[1]; $w=[];
    foreach (lista_narzedzi(eval("return ".$argv[2].";"), eval("return ".$argv[3].";")) as $n) {
      $p = (array) $n["inputSchema"]["properties"];
      if (isset($p["tag"])) { $w[] = $p["tag"]["pattern"]; }
    }
    echo count(array_unique($w)) === 1 ? $w[0] : "ROZJECHANE: " . implode(" / ", $w);' \
    "$KORZEN/serwer/narzedzia.php" "$LARAVEL" "$PELNE")"

echo; echo "RAZEM: $ok zdane, $zle niezdane"
[ "$zle" -eq 0 ]
