#!/usr/bin/env bash
# Sprawdza DZIAŁAJĄCE wdrożenie i nazywa przyczynę, gdy coś nie gra.
# Nie dotyka kodu ani bazy poza jedną rejestracją próbną, która kasuje się po dobie.
#
#   ./testy/sprawdz-wdrozenie.sh https://mcp.przyklad.pl [token-osobisty]
#
# Bez tokenu sprawdza wszystko do granicy uwierzytelnienia. Z tokenem idzie dalej
# i wykonuje initialize oraz tools/list, czyli to, co zrobi klient MCP.
set -u

ADRES=${1:-}
TOKEN=${2:-}
[ -n "$ADRES" ] || { echo "Podaj adres, np. https://mcp.przyklad.pl" >&2; exit 2; }
ADRES=${ADRES%/}

UA_PRZEGLADARKA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
CIALO_REJESTRACJI='{"client_name":"sprawdzenie wdrozenia","redirect_uris":["https://claude.ai/api/mcp/auth_callback"]}'
USTEREK=0

zielone() { printf '  \033[32mOK\033[0m   %s\n' "$1"; }
czerwone() { printf '  \033[31mBLAD\033[0m %s\n' "$1"; USTEREK=$((USTEREK + 1)); }
zolte()   { printf '  \033[33muwaga\033[0m %s\n' "$1"; }
rada()    { printf '         %s\n' "$1"; }

# kod_i_cialo <plik-na-cialo> <argumenty curla...>
kod() {
  local plik=$1; shift
  curl -sS -o "$plik" -w '%{http_code}' --max-time 20 "$@" 2>/dev/null || echo 000
}

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

echo
echo "Sprawdzam $ADRES"
echo
echo "--- 1. metadane OAuth ---"

K=$(kod "$TMP/zasob" "$ADRES/.well-known/oauth-protected-resource")
if [ "$K" = 200 ]; then zielone "/.well-known/oauth-protected-resource odpowiada"
else
  czerwone "/.well-known/oauth-protected-resource zwraca $K"
  rada "Klient MCP nie dowie się, gdzie jest serwer autoryzacji. Patrz README, punkt 4a."
fi

K=$(kod "$TMP/serwer" "$ADRES/.well-known/oauth-authorization-server")
if [ "$K" = 200 ] && grep -q registration_endpoint "$TMP/serwer"; then
  zielone "/.well-known/oauth-authorization-server ogłasza rejestrację klientów"
elif [ "$K" = 200 ]; then
  czerwone "metadane serwera autoryzacji bez registration_endpoint"
else
  czerwone "/.well-known/oauth-authorization-server zwraca $K"
fi

echo
echo "--- 2. rejestracja klienta (tu najczesciej lezy problem) ---"

# Najpierw z domyslnym naglowkiem curla - tak wyglada klient, ktory nie udaje przegladarki.
K=$(kod "$TMP/rej" -X POST "$ADRES/register" -H 'Content-Type: application/json' --data-binary "$CIALO_REJESTRACJI")
case "$K" in
  201)
    zielone "POST /register zwraca 201 - rejestracja dziala"
    ;;
  403)
    if grep -qi 'cloudflare' "$TMP/rej"; then
      czerwone "POST /register blokuje Cloudflare, nie Twoj serwer (403, strona Cloudflare)"
      rada "Zajrzyj w Security -> Events po Ray ID z odpowiedzi i zwolnij ten host albo sciezki"
      rada "/register i /token z reguly, ktora sie dopasowala. Szczegoly w README, 'Za Cloudflare'."
    else
      czerwone "POST /register zwraca 403"
    fi
    ;;
  404)
    czerwone "POST /register zwraca 404"
    rada "Albo wdrozony kod to nie ta wersja, albo nginx nie kieruje wszystkiego do index.php"
    rada "(brak try_files \$uri \$uri/ /index.php?\$args w vhoscie)."
    ;;
  500)
    czerwone "POST /register zwraca 500 - PHP nie domyka zadania"
    rada "Najczesciej nie moze otworzyc pliku bazy: zly wlasciciel, zle prawa albo open_basedir,"
    rada "ktory nie obejmuje katalogu z baza. Sprawdz log bledow PHP."
    ;;
  400)
    if grep -q 'Za du' "$TMP/rej"; then
      zolte "POST /register odrzucony limitem rejestracji - to znaczy, ze dziala"
    else
      czerwone "POST /register zwraca 400: $(head -c 200 "$TMP/rej")"
    fi
    ;;
  000)
    czerwone "POST /register bez odpowiedzi - serwer nieosiagalny albo zrywa polaczenie"
    ;;
  *)
    czerwone "POST /register zwraca $K"
    ;;
esac

# Ta sama proba, ale udajac przegladarke. Rozna odpowiedz = cos filtruje po User-Agent.
K2=$(kod "$TMP/rej2" -X POST "$ADRES/register" -H 'Content-Type: application/json' \
        -H "User-Agent: $UA_PRZEGLADARKA" --data-binary "$CIALO_REJESTRACJI")
if [ "$K" != "$K2" ]; then
  czerwone "to samo zadanie z naglowkiem przegladarki zwraca $K2, a bez niego $K"
  rada "Cos po drodze filtruje po User-Agent. Claude i ChatGPT wysylaja wlasny naglowek,"
  rada "wiec trafia na to samo co pierwsza proba - wyjatek musi obejmowac oba przypadki."
else
  zielone "naglowek User-Agent nie zmienia wyniku - nic nie filtruje po kliencie"
fi

echo
echo "--- 3. naglowek Authorization dociera do PHP ---"

K=$(kod "$TMP/bez" -X POST "$ADRES/mcp" -H 'Content-Type: application/json' -d '{}')
K3=$(kod "$TMP/zly" -X POST "$ADRES/mcp" -H 'Content-Type: application/json' \
        -H 'Authorization: Bearer na-pewno-nieistniejacy' -d '{}')

if [ "$K3" = 401 ] && grep -q invalid_token "$TMP/zly"; then
  zielone "nginx przekazuje Authorization do PHP-FPM"
elif [ "$K3" = 401 ] && grep -q invalid_request "$TMP/zly"; then
  czerwone "nginx NIE przekazuje naglowka Authorization do PHP-FPM"
  rada "Dodaj do vhosta: fastcgi_param HTTP_AUTHORIZATION \$http_authorization;  (README, punkt 4)"
  rada "Bez tego zaden klient MCP sie nie zaloguje, choc wszystko inne dziala."
elif [ "$K3" = 401 ]; then
  zolte "zly zeton daje 401, ale wdrozona wersja nie rozroznia przyczyn - warto zaktualizowac kod"
else
  czerwone "POST /mcp ze zlym zetonem zwraca $K3 zamiast 401"
fi

[ "$K" = 401 ] && zielone "/mcp bez zetonu odmawia dostepu" \
               || czerwone "/mcp bez zetonu zwraca $K zamiast 401"

echo
echo "--- 4. nic zbednego w katalogu strony ---"

# Katalog serwer/ jest katalogiem strony. Plik, ktory nie konczy sie na .php, nie
# przechodzi przez PHP - nginx odda go jako zwykly tekst. Kopia konfiguracji nazwana
# konfiguracja.php.bak albo .przed-... wystawia mape stron, nazwy kont systemowych
# i sciezki do pliku tokenow oraz bazy.
ZNALEZIONE=""
for N in konfiguracja.php.bak konfiguracja.php.save konfiguracja.php.old konfiguracja.php.orig \
         konfiguracja.php~ konfiguracja.txt tokeny.json tokeny.przyklad.json .env; do
  K=$(kod "$TMP/wyciek" "$ADRES/$N")
  if [ "$K" = 200 ] && grep -qE "uzytkownik|wykonawca|plik_tokenow|=>" "$TMP/wyciek" 2>/dev/null; then
    ZNALEZIONE="$ZNALEZIONE $N"
  fi
done
if [ -n "$ZNALEZIONE" ]; then
  czerwone "katalog strony wydaje pliki, ktorych nie powinien:$ZNALEZIONE"
  rada "Skasuj je z katalogu strony. Kopie konfiguracji trzymaj POZA nim - plik bez"
  rada "koncowki .php nie idzie przez PHP, wiec nginx oddaje jego tresc wprost."
else
  zielone "typowe kopie i pliki pomocnicze nie sa wystawione"
fi

echo
echo "--- 5. rozmowa MCP ---"
if [ -z "$TOKEN" ]; then
  zolte "pominieto - podaj token osobisty jako drugi argument, zeby sprawdzic tez to"
else
  K=$(kod "$TMP/ini" -X POST "$ADRES/mcp" -H 'Content-Type: application/json' \
         -H "Authorization: Bearer $TOKEN" \
         -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"sprawdzenie","version":"1"}}}')
  if [ "$K" = 200 ] && grep -q protocolVersion "$TMP/ini"; then
    zielone "initialize przechodzi"
  else
    czerwone "initialize zwraca $K: $(head -c 200 "$TMP/ini")"
  fi

  K=$(kod "$TMP/lista" -X POST "$ADRES/mcp" -H 'Content-Type: application/json' \
         -H "Authorization: Bearer $TOKEN" \
         -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}')
  if [ "$K" = 200 ] && grep -q '"tools"' "$TMP/lista"; then
    ILE=$(grep -o '"name"' "$TMP/lista" | wc -l)
    zielone "tools/list zwraca narzedzia (wpisow: $ILE)"
  else
    czerwone "tools/list zwraca $K: $(head -c 200 "$TMP/lista")"
  fi
fi

echo
if [ "$USTEREK" -eq 0 ]; then
  echo "Bez usterek. Mozna podpinac konektor."
else
  echo "Usterek: $USTEREK. Powyzej jest przy kazdej, co z nia zrobic."
fi
exit $([ "$USTEREK" -eq 0 ] && echo 0 || echo 1)
