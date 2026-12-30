#!/usr/bin/env bash
# Przeplyw OAuth 2.1 i protokol MCP. Uruchamiac przez testy/uruchom.sh.
# Pelna proba przeplywu OAuth 2.1 + MCP. Uruchamiac z katalogu harness.
# SB i PORT ustawia testy/uruchom.sh
: "${SB:?uruchom przez testy/uruchom.sh}"; : "${PORT:=8911}"
B=http://127.0.0.1:$PORT
TOK=$(cat "$SB/token.txt")
# czysta baza na kazdy przebieg - limit rejestracji inaczej blokuje powtorke
for f in "$SB"/oauth.sqlite*; do [ -e "$f" ] && rm -f "$f"; done
ok=0; zle=0
spr() { # spr "opis" "oczekiwane" "otrzymane"
  if [[ "$3" == *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
  else echo "  BLAD $1"; echo "        oczekiwano: $2"; echo "        otrzymano : ${3:0:220}"; zle=$((zle+1)); fi
}

echo "--- 1. odkrywanie ---"
spr "metadane zasobu" '"resource"' "$(curl -sS $B/.well-known/oauth-protected-resource)"
spr "metadane serwera" '"code_challenge_methods_supported":["S256"]' "$(curl -sS $B/.well-known/oauth-authorization-server)"

echo "--- 2. rejestracja klienta ---"
REJ=$(curl -sS -X POST $B/register -H 'Content-Type: application/json' \
  -d '{"client_name":"Claude","redirect_uris":["https://claude.ai/api/mcp/auth_callback"]}')
spr "rejestracja zwraca client_id" '"client_id":"kli_' "$REJ"
CID=$(echo "$REJ" | php -r 'echo json_decode(stream_get_contents(STDIN),true)["client_id"]??"";')
spr "odrzuca redirect_uri po http" 'invalid_client_metadata' \
  "$(curl -sS -X POST $B/register -H 'Content-Type: application/json' -d '{"redirect_uris":["http://zly.example/cb"]}')"

echo "--- 3. PKCE ---"
VER=$(php -r 'echo rtrim(strtr(base64_encode(random_bytes(32)),"+/","-_"),"=");')
CH=$(php -r '$v=$argv[1];echo rtrim(strtr(base64_encode(hash("sha256",$v,true)),"+/","-_"),"=");' "$VER")
RU=https://claude.ai/api/mcp/auth_callback
Q="client_id=$CID&redirect_uri=$(php -r 'echo urlencode($argv[1]);' "$RU")&code_challenge=$CH&code_challenge_method=S256&state=ABC123&response_type=code"

spr "ekran zgody sie pokazuje" 'Podaj swój token osobisty' "$(curl -sS "$B/authorize?$Q")"
spr "brak PKCE odrzucony" 'Wymagam PKCE' "$(curl -sS "$B/authorize?client_id=$CID&redirect_uri=$(php -r 'echo urlencode($argv[1]);' "$RU")&response_type=code")"
spr "cudzy adres powrotu odrzucony" 'Adres powrotu nie zgadza' \
  "$(curl -sS "$B/authorize?client_id=$CID&redirect_uri=https%3A%2F%2Fobcy.przyklad%2Fcb&code_challenge=$CH&code_challenge_method=S256")"
spr "nieznany klient odrzucony" 'Nie znam tego klienta' \
  "$(curl -sS "$B/authorize?client_id=kli_nieistnieje&redirect_uri=$(php -r 'echo urlencode($argv[1]);' "$RU")&code_challenge=$CH&code_challenge_method=S256")"

echo "--- 4. zgoda ---"
spr "zly token osobisty odrzucony" 'Ten token nie jest mi znany' \
  "$(curl -sS -X POST "$B/authorize" -d "$Q" --data-urlencode "token=zlytoken")"
LOK=$(curl -sS -i -X POST "$B/authorize" -d "$Q" --data-urlencode "token=$TOK" | tr -d '\r' | grep -i '^location:')
spr "dobry token daje przekierowanie z kodem" 'code=' "$LOK"
spr "state zachowany" 'state=ABC123' "$LOK"
KOD=$(echo "$LOK" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p')

echo "--- 5. wymiana kodu ---"
spr "zly weryfikator PKCE odrzucony" 'PKCE się nie zgadza' \
  "$(curl -sS -X POST $B/token -d "grant_type=authorization_code&client_id=$CID&code=$KOD" \
     --data-urlencode "redirect_uri=$RU" --data-urlencode "code_verifier=nieprawidlowy")"
spr "kod jednorazowy mimo nieudanej wymiany" 'Kod nieznany albo przeterminowany' \
  "$(curl -sS -X POST $B/token -d "grant_type=authorization_code&client_id=$CID&code=$KOD" \
     --data-urlencode "redirect_uri=$RU" --data-urlencode "code_verifier=$VER")"

# swiezy kod do dalszych prob
LOK2=$(curl -sS -i -X POST "$B/authorize" -d "$Q" --data-urlencode "token=$TOK" | tr -d '\r' | grep -i '^location:')
KOD2=$(echo "$LOK2" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p')
ZET=$(curl -sS -X POST $B/token -d "grant_type=authorization_code&client_id=$CID&code=$KOD2" \
      --data-urlencode "redirect_uri=$RU" --data-urlencode "code_verifier=$VER")
spr "poprawna wymiana daje zeton" '"access_token"' "$ZET"
AT=$(echo "$ZET" | php -r 'echo json_decode(stream_get_contents(STDIN),true)["access_token"]??"";')
RT=$(echo "$ZET" | php -r 'echo json_decode(stream_get_contents(STDIN),true)["refresh_token"]??"";')

echo "--- 6. odswiezanie ---"
ZET2=$(curl -sS -X POST $B/token -d "grant_type=refresh_token&client_id=$CID" --data-urlencode "refresh_token=$RT")
spr "odswiezenie dziala" '"access_token"' "$ZET2"
spr "stary zeton odswiezenia juz nie dziala (rotacja)" 'nieznany albo przeterminowany' \
  "$(curl -sS -X POST $B/token -d "grant_type=refresh_token&client_id=$CID" --data-urlencode "refresh_token=$RT")"

echo "--- 7. MCP ---"
mcp() { curl -sS -X POST $B/mcp -H "Authorization: Bearer $1" -H 'Content-Type: application/json' -d "$2"; }
spr "brak naglowka Authorization rozpoznany osobno" 'invalid_request' "$(curl -sS -X POST $B/mcp -d '{}')"
spr "i wskazuje na vhost nginx" 'fastcgi_param HTTP_AUTHORIZATION' "$(curl -sS -X POST $B/mcp -d '{}')"
spr "zly zeton to inny blad niz brak naglowka" 'invalid_token' \
  "$(curl -sS -X POST $B/mcp -H 'Authorization: Bearer nieistniejacy' -d '{}')"
spr "i mowi, ze naglowek jednak dotarl" 'Nginx przekazuje naglowek poprawnie' \
  "$(curl -sS -X POST $B/mcp -H 'Authorization: Bearer nieistniejacy' -d '{}')"
spr "naglowek WWW-Authenticate wskazuje metadane" 'resource_metadata=' \
  "$(curl -sS -i -X POST $B/mcp -d '{}' | tr -d '\r' | grep -i www-authenticate)"
spr "initialize uzgadnia wersje klienta" '"protocolVersion":"2025-03-26"' \
  "$(mcp "$AT" '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}')"
LISTA=$(mcp "$AT" '{"jsonrpc":"2.0","id":2,"method":"tools/list"}')
spr "tools/list ma komplet narzedzi" '"purge"' "$LISTA"
ILE=$(echo "$LISTA" | php -r '$d=json_decode(stream_get_contents(STDIN),true);echo count($d["result"]["tools"]??[]);')
# Liczba pilnuje, zeby narzedzie nie wyparowalo po cichu z listy ani sie na niej nie pojawilo
# bez testu. Rosnie razem z NARZEDZIA w serwer/narzedzia.php.
spr "dokladnie 11" "11" "$ILE"
spr "token osobisty dziala tez wprost" '"result"' "$(mcp "$TOK" '{"jsonrpc":"2.0","id":3,"method":"tools/list"}')"
spr "wdroz na stronie bez zapisu odrzucony" 'wyłączony zapis' \
  "$(mcp "$AT" '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"wdroz","arguments":{"domena":"blog.przyklad.pl"}}}')"
spr "wdroz na WordPressie tlumaczy dlaczego" 'panelu WordPressa' \
  "$(mcp "$AT" '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"wdroz","arguments":{"domena":"blog.przyklad.pl"}}}')"
spr "nieznana domena odrzucona" "Nie znam strony" \
  "$(mcp "$AT" '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"status","arguments":{"domena":"obcy.przyklad"}}}')"
spr "wstrzykniecie w tag odrzucone" 'nie wygląda na tag' \
  "$(mcp "$AT" '{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"wdroz","arguments":{"domena":"sklep.przyklad.pl","tag":"prod-x; rm -rf /"}}}')"
spr "odczyt dochodzi do wykonawcy z wlasciwym uzytkownikiem" 'SUDO runas=przyklad-blog' \
  "$(mcp "$AT" '{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"status","arguments":{"domena":"blog.przyklad.pl"}}}')"
spr "nieznana metoda" 'Nie znam metody' "$(mcp "$AT" '{"jsonrpc":"2.0","id":9,"method":"bzdura"}')"
spr "powiadomienie bez odpowiedzi (202)" '202' \
  "$(curl -sS -o /dev/null -w '%{http_code}' -X POST $B/mcp -H "Authorization: Bearer $AT" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}')"

echo
echo "RAZEM: $ok zdane, $zle niezdane"
[ "$zle" -eq 0 ]
