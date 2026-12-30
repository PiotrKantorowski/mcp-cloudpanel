#!/usr/bin/env bash
# Proby wykonawcy mcp-akcja dla narzedzi przedwdrozeniowych: bateria, podglad_wdrozenia,
# przygotuj_paczke. Zestaw z testy/uruchom.sh sprawdza warstwe PHP (co w ogole dojdzie do sudo);
# tutaj sprawdzamy to, co robi sam skrypt na koncie strony.
#
# Piaskownica: wlasny HOME w katalogu tymczasowym, prawdziwe repozytorium gita jako kopia robocza
# i atrapa $APP z plikiem RELEASE. Nic poza tym katalogiem nie jest dotykane.
#
# PHP 8.4 i Composera na maszynie testowej zwykle nie ma, wiec sciezki, ktore ich wymagaja,
# dostaja atrape w PATH. Atrapa bateria.py zapisuje gotowe podsumowanie - sprawdzamy
# nasze czytanie werdyktu, a nie PHPUnit.
set -uo pipefail
KORZEN=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
AKCJA="$KORZEN/instalacja/mcp-akcja"
DOM=sklep.przyklad.pl

PIASEK=$(mktemp -d -t mcp-akcja-XXXXXX)
trap 'rm -rf "$PIASEK"' EXIT

ok=0; zle=0
spr() { if [[ "$3" == *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
        else echo "  BLAD $1"; echo "        oczekiwano: $2"; echo "        otrzymano : ${3:0:400}"; zle=$((zle+1)); fi; }
nie_ma() { if [[ "$3" != *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
        else echo "  BLAD $1"; echo "        nie powinno byc: $2"; zle=$((zle+1)); fi; }

# --- piaskownica ------------------------------------------------------------
export HOME="$PIASEK/dom"
mkdir -p "$HOME/apps/$DOM" "$HOME/bin"
APP="$HOME/apps/$DOM"
export PATH="$HOME/bin:$PATH"

# atrapy: php84 podaje sie za 8.4, composer i npm nic nie robia
cat > "$HOME/bin/php84" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = "-r" ] && { echo -n "8.4"; exit 0; }
exit 0
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME/bin/npm"
# Atrapa composera zachowuje sie jak prawdziwy: zapisuje, ktore php znalazla w PATH, i pod
# zlym php odmawia tak samo jak composer wobec zaleznosci Symfony 8.
cat > "$HOME/bin/composer" <<'EOF'
#!/usr/bin/env bash
readlink -f "$(command -v php)" > "$HOME/composer-widzi-php.txt" 2>/dev/null \
  || echo "brak php w PATH" > "$HOME/composer-widzi-php.txt"
if [ -f "$HOME/ZEPSUJ_COMPOSER" ]; then
  echo "Your requirements could not be resolved to an installable set of packages." >&2
  echo "  - symfony/console v8.0.0 requires php >=8.4.1 -> zaleznosc wymaga PHP 8.4" >&2
  exit 2
fi
exit 0
EOF
chmod +x "$HOME/bin/"*

WARSZTAT="$HOME/warsztat/$DOM"
mkdir -p "$WARSZTAT/tools" "$WARSZTAT/database/migrations" "$WARSZTAT/vendor"
git -C "$WARSZTAT" init -q -b main
git -C "$WARSZTAT" config user.email proba@przyklad.pl
git -C "$WARSZTAT" config user.name Proba

# atrapa baterii: zapisuje podsumowanie z pliku WERDYKT, jesli jest
cat > "$WARSZTAT/tools/bateria.py" <<'EOF'
import json, pathlib, sys
log = pathlib.Path(sys.argv[1])
log.parent.mkdir(parents=True, exist_ok=True)
log.write_text("atrapa", encoding="utf-8")
wzor = pathlib.Path(__file__).with_name("WERDYKT.json")
pathlib.Path(str(log) + ".summary.json").write_text(wzor.read_text(encoding="utf-8"), encoding="utf-8")
sys.exit(0 if json.loads(wzor.read_text(encoding="utf-8"))["verdict"] == "ZIELONA" else 1)
EOF
werdykt() { # $1 ZIELONA|CZERWONA, $2 pominiete
  cat > "$WARSZTAT/tools/WERDYKT.json" <<EOF
{"verdict": "$1", "exit_code": 0, "head_before": "aaa111", "head_after": "aaa111",
 "dirty": "", "phpunit": {"tool":"phpunit","result":"passed","tests":120,"passed":$((120-$2)),"skipped":$2}}
EOF
}
werdykt ZIELONA 0

echo ".env.example pierwsza=1" > "$WARSZTAT/.env.example"
echo "{}" > "$WARSZTAT/composer.lock"
echo "{}" > "$WARSZTAT/package-lock.json"
echo "<?php // start" > "$WARSZTAT/plik.php"
git -C "$WARSZTAT" add -A >/dev/null
git -C "$WARSZTAT" commit -qm "start"
BAZOWY=$(git -C "$WARSZTAT" rev-parse HEAD)

# drugi commit = tresc tagu: nowa migracja, zmiana .env.example i composer.lock
echo "<?php // migracja" > "$WARSZTAT/database/migrations/2026_12_01_000000_nowa_tabela.php"
echo ".env.example pierwsza=1"$'\n'"DRUGA=2" > "$WARSZTAT/.env.example"
echo '{"zmiana":1}' > "$WARSZTAT/composer.lock"
echo "<?php // zmieniony" > "$WARSZTAT/plik.php"
git -C "$WARSZTAT" add -A >/dev/null
git -C "$WARSZTAT" commit -qm "wydanie"
git -C "$WARSZTAT" tag prod-1
sleep 1
git -C "$WARSZTAT" tag prod-10   # pozniejszy, ale alfabetycznie wczesniejszy niz prod-9
sleep 1
git -C "$WARSZTAT" tag prod-9    # najnowszy po dacie utworzenia

printf '%s %s\n' "$BAZOWY" "2026-12-01T00:00:00Z" > "$APP/RELEASE"

uruchom() { bash "$AKCJA" "$1" "$DOM" "${2:-}" 2>&1; }

echo "--- podglad_wdrozenia ---"
W=$(uruchom podglad_wdrozenia prod-1)
spr "pokazuje wskazany tag"                 "Tag:           prod-1" "$W"
spr "pokazuje wdrozony commit z RELEASE"    "Teraz dziala:  $BAZOWY" "$W"
spr "wypisuje zmieniony plik"               "plik.php" "$W"
spr "wypisuje nowa migracje"                "2026_12_01_000000_nowa_tabela.php" "$W"
spr "pokazuje roznice w .env.example"       "+DRUGA=2" "$W"
spr "mowi, ze composer.lock sie zmienil"    "composer.lock:     ZMIENIONY" "$W"
spr "mowi, ze package-lock bez zmian"       "package-lock.json: bez zmian" "$W"
spr "podaje rozmiar zrodel"                 "Zrodla tagu:" "$W"
spr "konczy sie zapewnieniem o braku zmian" "Nic nie zostalo zmienione" "$W"

# prod-1, prod-9 i prod-10 wisza na tym samym commicie i sa tagami lekkimi, wiec maja te sama
# date. Przy remisie ma wygrac wyzszy numer, a nie kolejnosc alfabetyczna (ta dalaby prod-1).
spr "przy rownej dacie wygrywa wyzszy numer, nie alfabet" "Tag:           prod-10" "$(uruchom podglad_wdrozenia)"

# A gdy daty sie roznia, decyduje data - nawet jesli numer jest nizszy.
git -C "$WARSZTAT" commit -q --allow-empty -m "pozniejsze wydanie" --date="2027-01-01T00:00:00" \
  >/dev/null 2>&1 && GIT_COMMITTER_DATE="2027-01-01T00:00:00" git -C "$WARSZTAT" commit -q --amend --no-edit --date="2027-01-01T00:00:00" >/dev/null 2>&1
git -C "$WARSZTAT" tag prod-2
spr "pozniejszy commit wygrywa mimo nizszego numeru" "Tag:           prod-2" "$(uruchom podglad_wdrozenia)"
git -C "$WARSZTAT" tag -d prod-2 >/dev/null
git -C "$WARSZTAT" reset -q --hard HEAD~1
spr "nieznany tag odrzucony"      "Nie ma tagu prod-999" "$(uruchom podglad_wdrozenia prod-999)"
spr "tag spoza wzorca odrzucony"  "Niedozwolony tag"     "$(uruchom podglad_wdrozenia main)"

# podglad to sam odczyt: HEAD, drzewo robocze i $APP maja zostac nietkniete
PRZED_HEAD=$(git -C "$WARSZTAT" rev-parse HEAD)
PRZED_APP=$(cd "$APP" && find . -type f | sort | xargs sha256sum 2>/dev/null)
uruchom podglad_wdrozenia prod-1 >/dev/null
spr "podglad nie przestawil HEAD"       "$PRZED_HEAD" "$(git -C "$WARSZTAT" rev-parse HEAD)"
spr "podglad nie zabrudzil drzewa"      "czyste" "$([ -z "$(git -C "$WARSZTAT" status --porcelain)" ] && echo czyste || echo brudne)"
spr "podglad nie ruszyl aplikacji"      "$PRZED_APP" "$(cd "$APP" && find . -type f | sort | xargs sha256sum 2>/dev/null)"

echo "--- podglad bez pliku RELEASE ---"
mv "$APP/RELEASE" "$PIASEK/RELEASE.schowany"
W=$(uruchom podglad_wdrozenia prod-1)
spr "mowi wprost, ze nie wie, co dziala" "nie wiem, co dziala teraz" "$W"
spr "mimo to podaje rozmiar zrodel"      "Rozmiar zrodel tagu:" "$W"
mv "$PIASEK/RELEASE.schowany" "$APP/RELEASE"

echo "--- bateria ---"
W=$(uruchom bateria)
spr "werdykt z pliku podsumowania"   "Werdykt:       ZIELONA" "$W"
spr "podaje kopie robocza"           "Kopia robocza: $WARSZTAT" "$W"
spr "podaje sciezke logu"            "$HOME/logs/bateria/$DOM-" "$W"
spr "podaje liczbe zaliczonych"      "Zaliczone:     120" "$W"
spr "pominiete wypisane takze przy zerze" "Pominiete:     0" "$W"
spr "mowi, czego bateria nie obejmuje"    "Testy JavaScript" "$W"

werdykt ZIELONA 11
W=$(uruchom bateria)
spr "liczba pominietych z podsumowania"      "Pominiete:     11" "$W"
spr "zielona z pominietymi niesie ostrzezenie" "nie jest poswiadczeniem" "$W"
spr "ostrzezenie nazywa MariaDB"               "MariaDB" "$W"

werdykt CZERWONA 0
W=$(uruchom bateria); KOD_CZERWONY=$?
spr "czerwony werdykt widoczny"  "Werdykt:       CZERWONA" "$W"
bash "$AKCJA" bateria "$DOM" >/dev/null 2>&1; spr "czerwona bateria konczy sie bledem" "1" "$?"
werdykt ZIELONA 0
bash "$AKCJA" bateria "$DOM" >/dev/null 2>&1; spr "zielona bateria konczy sie sukcesem" "0" "$?"

# Werdykt ma byc czytany z rozparsowanego JSON-a, nie wyszukiwany w surowym tekscie.
# Zapis bez spacji po dwukropku to legalny JSON; gdyby liczyl sie ksztalt tekstu,
# kazdy przebieg stalby sie czerwony, a wypisane podsumowanie dalej mowiloby ZIELONA.
printf '%s' '{"verdict":"ZIELONA","exit_code":0,"head_before":"a","head_after":"a","dirty":"","phpunit":{"tool":"phpunit","result":"passed","tests":5,"passed":5,"skipped":0}}' \
  > "$WARSZTAT/tools/WERDYKT.json"
W=$(uruchom bateria); KOD=$?
spr "zwarty JSON czytany tak samo"            "Werdykt:       ZIELONA" "$W"
spr "i daje ten sam kod wyjscia"              "0" "$KOD"
werdykt ZIELONA 0

echo "--- odmowy, gdy czegos brakuje ---"
mv "$WARSZTAT/vendor" "$PIASEK/vendor"
spr "brak vendor nazwany wprost" "composer" "$(uruchom bateria)"
# Podpowiedz musi kierowac do composera URUCHOMIONEGO POD 8.4. Golo "composer install" wzialoby
# domyslne php (8.3) i odbiloby sie od zaleznosci wymagajacych >=8.4.1 - czyli odtworzyloby
# dokladnie ten blad, ktory ta podpowiedz ma usunac.
spr "podpowiedz nie kaze uruchamiac golego composera" "command -v composer" "$(uruchom bateria)"
mv "$PIASEK/vendor" "$WARSZTAT/vendor"

mv "$HOME/warsztat" "$PIASEK/warsztat"
W=$(uruchom bateria)
spr "brak kopii roboczej nazwany wprost"      "Nie ma kopii roboczej" "$W"
spr "odmowa tlumaczy, czemu nie uzywamy \$APP" "git archive" "$W"
spr "odmowa podaje polecenie do wykonania"     "git clone" "$W"
mv "$PIASEK/warsztat" "$HOME/warsztat"

echo "--- przygotuj_paczke ---"
spr "tag spoza wzorca odrzucony" "Niedozwolony tag" "$(uruchom przygotuj_paczke main)"
spr "nieznany tag odrzucony"     "Nie ma tagu prod-999" "$(uruchom przygotuj_paczke prod-999)"
W=$(uruchom przygotuj_paczke prod-1)
spr "buduje do katalogu paczek"          "$HOME/paczki/$DOM/prod-1-" "$W"
spr "wypisuje sumy kontrolne"            ".sha256" "$W"
spr "podaje sume calej paczki"           "SHA-256 tgz:" "$W"
spr "mowi, ze aplikacja nietknieta"      "nie zostala tknieta" "$W"
spr "powtarza, ze wdrozenie to osobny krok" "osobny krok" "$W"
# Piaskownica nie ma zdalnego 'origin', wiec odswiezanie tagow musi zawiesc. Ma to byc
# informacja, a nie koniec pracy: bez tego kazda kopia robocza bez dostepu do sieci
# przestawalaby budowac paczki.
spr "nieudane odswiezenie tagow jest zglaszane"  "nie udalo sie odswiezyc tagow" "$W"
spr "i mimo to paczka powstaje"                  "SHA-256 tgz:" "$W"
spr "paczka faktycznie powstala"         "jest" "$(ls "$HOME/paczki/$DOM"/prod-1-*.tgz >/dev/null 2>&1 && echo jest || echo brak)"
spr "sumy faktycznie powstaly"           "jest" "$(ls "$HOME/paczki/$DOM"/prod-1-*.sha256 >/dev/null 2>&1 && echo jest || echo brak)"
# deploy/wdroz.sh bez .commit odmawia wdrozenia - z niego bierze sie wpis w $APP/RELEASE.
# -type d, bo obok katalogu paczki leza prod-1-*.tgz i prod-1-*.sha256 i zwykly glob
# zlapalby plik zamiast katalogu.
KAT=$(find "$HOME/paczki/$DOM" -maxdepth 1 -type d -name 'prod-1-*' | tail -1)
SHA_TAGU=$(git -C "$WARSZTAT" rev-parse "refs/tags/prod-1^{commit}")
spr "paczka niesie SHA wydania w .commit" "$SHA_TAGU" "$(cat "$KAT/.commit" 2>/dev/null || echo brak)"
spr "SHA wydania wchodzi do sum kontrolnych" ".commit" "$(cat "$KAT.sha256")"
nie_ma "node_modules nie zostaje w paczce" "node_modules" "$(ls -a "$KAT")"

# Composer startuje przez "#!/usr/bin/env php". Gdyby budowa nie podkladala PHP 8.4 jako "php",
# composer poszedlby pod domyslnym 8.3 i odmowil zaleznosci Symfony 8 (>=8.4.1) - czyli dokladnie
# to, co w repozytorium aplikacji opisano jako "Composer na serwerze nie dziala".
spr "composer widzi php84 jako php"   "$HOME/bin/php84" "$(cat "$HOME/composer-widzi-php.txt" 2>/dev/null || echo brak)"

echo "--- nieudana budowa mowi, co poszlo nie tak ---"
echo "zepsute" > "$HOME/ZEPSUJ_COMPOSER"
W=$(uruchom przygotuj_paczke prod-1)
spr "melduje niepowodzenie"              "Krok nie powiodl sie"      "$W"
spr "pokazuje powod, nie sam fakt"       "zaleznosc wymaga PHP 8.4"  "$W"
spr "wskazuje pelny dziennik"            "budowa.log"                "$W"
rm -f "$HOME/ZEPSUJ_COMPOSER"
nie_ma "budowa nie dotknela aplikacji"   "nowa_tabela" "$(ls -R "$APP")"
spr "aplikacja nadal ma stary RELEASE"   "$BAZOWY" "$(cat "$APP/RELEASE")"

echo "--- npm: z katalogu domowego albo wcale ---"
echo "{}" > "$WARSZTAT/package.json"; git -C "$WARSZTAT" add package.json; git -C "$WARSZTAT" commit -qm "front-end"; git -C "$WARSZTAT" tag prod-npm
mv "$HOME/bin/npm" "$PIASEK/npm"
# PATH bez zadnego npm, zeby wynik nie zalezal od maszyny.
mkdir -p "$PIASEK/bez-npm"; for p in bash env git tar find sort xargs sha256sum mktemp ln rm mkdir cat date dirname readlink id wc cut tail timeout grep ls python3 head gzip; do k=/usr/bin/$p; [ -x "$k" ] || k=$(command -v "$p"); ln -sf "$k" "$PIASEK/bez-npm/$p"; done
bez_npm() { PATH="$HOME/bin:$PIASEK/bez-npm" bash "$AKCJA" przygotuj_paczke "$DOM" prod-npm 2>&1; }
W=$(bez_npm); KOD=$?
spr "bez npm paczka nie jest gotowa"     "NIE jest gotowa" "$W"
spr "i konczy sie bledem"                "1" "$KOD"
nie_ma "i nie dostaje sum kontrolnych"   "sha256" "$(ls "$HOME/paczki/$DOM" | grep prod-npm)"
mkdir -p "$HOME/node/bin"; mv "$PIASEK/npm" "$HOME/node/bin/npm"
spr "npm z katalogu domowego wystarcza"  "SHA-256 tgz:" "$(bez_npm)"
mv "$HOME/node/bin/npm" "$HOME/bin/npm"; git -C "$WARSZTAT" tag -d prod-npm >/dev/null; git -C "$WARSZTAT" reset -q --hard HEAD~1

echo "--- oznacz ---"
# Prawdziwe zdalne repozytorium (gole, na dysku), zeby sprawdzic wysylke tagu, a nie jej atrape.
ZDALNE="$PIASEK/zdalne.git"
git init -q --bare "$ZDALNE"
git -C "$WARSZTAT" remote add origin "$ZDALNE"
git -C "$WARSZTAT" push -q origin main --tags
zdalny() { git -C "$ZDALNE" rev-parse --verify --quiet "refs/tags/$1^{commit}" || echo brak; }
echo "<?php // trzeci" > "$WARSZTAT/plik.php"; git -C "$WARSZTAT" commit -qam "Merge pull request #13 from x/trzeci"
TRZECI=$(git -C "$WARSZTAT" rev-parse HEAD)
spr "commit spoza zdalnej galezi glownej odrzucony" "nie jest na galezi main" "$(uruchom oznacz "$TRZECI:13")"
git -C "$WARSZTAT" push -q origin main
DZIEN=$(TZ=Europe/Warsaw date +%Y%m%d)
W=$(uruchom oznacz "$TRZECI:13")
spr "nadaje nazwe z data i numerem"         "Tag:      prod-$DZIEN-1" "$W"
spr "tag dotarl do zdalnego repozytorium"   "$TRZECI" "$(zdalny "prod-$DZIEN-1")"
spr "mowi, ile commitow dojdzie"            "Dojdzie:  2 commitow" "$W"
spr "mowi, ze nic nie wdrozyl"              "Nic nie zostalo wdrozone" "$W"
spr "tag jest opisany, nie lekki"           "tag" "$(git -C "$ZDALNE" cat-file -t "refs/tags/prod-$DZIEN-1")"
ADN=$(git -C "$ZDALNE" tag -l --format='%(contents)' "prod-$DZIEN-1")
spr "adnotacja ma numer PR"                 "PR: #13" "$ADN"
spr "adnotacja ma pelny SHA"                "Commit: $TRZECI" "$ADN"
spr "adnotacja ma zgode wlasciciela"        "Zgoda: polecenie wlasciciela w rozmowie" "$ADN"
spr "adnotacja mowi, kto zalozyl"           "Zalozyl: asystent przez serwer MCP" "$ADN"
spr "podglad bierze nowy tag jako najnowszy" "prod-$DZIEN-1" "$(uruchom podglad_wdrozenia)"
spr "drugi raz ten sam commit: bez nowego tagu" "ma juz tag prod-$DZIEN-1" "$(uruchom oznacz "$TRZECI:13")"
spr "i zdalnie nadal nie ma drugiego"       "brak" "$(zdalny "prod-$DZIEN-2")"

echo "<?php // czwarty" > "$WARSZTAT/plik.php"; git -C "$WARSZTAT" commit -qam "Czwarty (#14)"; git -C "$WARSZTAT" push -q origin main
CZWARTY=$(git -C "$WARSZTAT" rev-parse HEAD)
spr "istniejacy tag nie jest przesuwany"    "nie przesuwam" "$(uruchom oznacz "$CZWARTY:14:prod-$DZIEN-1")"
spr "i nadal wskazuje poprzedni commit"     "$TRZECI" "$(zdalny "prod-$DZIEN-1")"
spr "nazwa galezi odrzucona"                "Niedozwolony commit" "$(uruchom oznacz main:14)"
spr "tag spoza wzorca odrzucony"            "Niedozwolony tag" "$(uruchom oznacz "$CZWARTY:14:v1")"
spr "nieznany commit odrzucony"             "Nie ma commitu" "$(uruchom oznacz 0123456789abcdef0123456789abcdef01234567:14)"

spr "brak numeru PR odrzucony"              "Niedozwolony numer PR" "$(uruchom oznacz "$CZWARTY")"
spr "PR jako tekst odrzucony"               "Niedozwolony numer PR" "$(uruchom oznacz "$CZWARTY:prod-1")"
spr "PR spoza wydania odrzucony"            "nie wnosi PR #99" "$(uruchom oznacz "$CZWARTY:99")"
spr "numer bedacy poczatkiem innego tez"    "nie wnosi PR #1 " "$(uruchom oznacz "$CZWARTY:1")"
spr "po odmowach nadal bez tagu"            "brak" "$(zdalny "prod-$DZIEN-2")"

# Zdalne odmawia zapisu: tag nie moze zostac lokalnie, bo przygotuj_paczke uznaloby go za zgode.
printf '#!/bin/sh\necho "klucz tylko do odczytu" >&2; exit 1\n' > "$ZDALNE/hooks/pre-receive"; chmod +x "$ZDALNE/hooks/pre-receive"
W=$(uruchom oznacz "$CZWARTY:14"); KOD=$?
spr "odmowa zdalnego jest bledem"           "1" "$KOD"
spr "odmowa podaje powod"                   "klucz tylko do odczytu" "$W"
spr "lokalny tag po odmowie usuniety"       "brak" "$(git -C "$WARSZTAT" rev-parse --verify --quiet "refs/tags/prod-$DZIEN-2" || echo brak)"
rm -f "$ZDALNE/hooks/pre-receive"

W=$(uruchom oznacz "${CZWARTY:0:10}:14")
spr "kolejny commit dostaje kolejny numer"  "Tag:      prod-$DZIEN-2" "$W"
spr "skrot SHA rozwiniety w adnotacji"      "Commit: $CZWARTY" "$(git -C "$ZDALNE" tag -l --format='%(contents)' "prod-$DZIEN-2")"
spr "ostrzega o innych PR w wydaniu"        "wnosi tez inne PR: #13" "$W"
spr "inne PR takze w adnotacji"             "Razem z nim: #13" "$(git -C "$ZDALNE" tag -l --format='%(contents)' "prod-$DZIEN-2")"

echo "<?php // piaty" > "$WARSZTAT/plik.php"; git -C "$WARSZTAT" commit -qam "Merge pull request #15 from x/piaty"; git -C "$WARSZTAT" push -q origin main
PIATY=$(git -C "$WARSZTAT" rev-parse HEAD); cp "$APP/RELEASE" "$PIASEK/RELEASE.kopia"
echo "<?php // szosty" > "$WARSZTAT/plik.php"; git -C "$WARSZTAT" commit -qam "szosty"; git -C "$WARSZTAT" push -q origin main
printf '%s %s\n' "$(git -C "$WARSZTAT" rev-parse HEAD)" "2026-12-25T00:00:00Z" > "$APP/RELEASE"
spr "commit starszy niz dzialajacy odrzucony" "jest starszy niz wersja" "$(uruchom oznacz "$PIATY:15")"
cp "$PIASEK/RELEASE.kopia" "$APP/RELEASE"

git -C "$WARSZTAT" remote set-url origin "$PIASEK/nie-ma-takiego.git"
spr "bez polaczenia z repozytorium odmawia" "nie zakladam tagu" "$(uruchom oznacz "$PIATY:15")"

echo "--- domena nadal pilnowana ---"
spr "niedozwolona domena odrzucona przed czymkolwiek" "Niedozwolona domena" \
  "$(bash "$AKCJA" podglad_wdrozenia '../../etc' 2>&1)"

echo; echo "RAZEM: $ok zdane, $zle niezdane"
[ "$zle" -eq 0 ]
