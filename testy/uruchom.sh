#!/usr/bin/env bash
# Buduje piaskownice i uruchamia caly zestaw prob. Nie instaluje niczego
# i nie dotyka niczego poza wlasnym katalogiem tymczasowym.
#
#   testy/uruchom.sh
#
# Wymaga: php (>= 8.1) z pdo_sqlite, curl.
set -euo pipefail
KORZEN=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SB=$(mktemp -d -t mcp-testy-XXXXXX)
PORT=${MCP_PORT_TESTOWY:-8911}
export SB KORZEN PORT
sprzataj() {
  [ -n "${PID1:-}" ] && kill "$PID1" 2>/dev/null || true
  [ -n "${PID2:-}" ] && kill "$PID2" 2>/dev/null || true
  [ -n "${PID3:-}" ] && kill "$PID3" 2>/dev/null || true
  rm -rf "$SB"
}
trap sprzataj EXIT

for p in php curl; do
  command -v "$p" >/dev/null || { echo "Brakuje programu: $p"; exit 1; }
done
php -r 'exit(extension_loaded("pdo_sqlite")?0:1);' || { echo "PHP bez pdo_sqlite."; exit 1; }

mkdir -p "$SB/serwer" "$SB/zepsuty" "$SB/logs" "$SB/bin"

# token testowy
TOK="TESTOWYtoken1234567890abcdefghijklmnop"
php -r '$t=$argv[1];file_put_contents($argv[2],json_encode([hash("sha256",$t)=>"Osoba testowa"]));' "$TOK" "$SB/tokeny.json"
printf '%s' "$TOK" > "$SB/token.txt"

# atrapa wykonawcy: wypisuje dokladnie to, co dostala
cat > "$SB/bin/atrapa-akcja" <<'EOF'
#!/bin/bash
echo "WYKONAWCA argv: [$1] [$2] [$3]"
EOF
# atrapa sudo: pokazuje, jako kto mialoby pojsc wywolanie
cat > "$SB/bin/sudo" <<'EOF'
#!/bin/bash
args=("$@"); i=0; runas=""
while [ $i -lt ${#args[@]} ]; do
  case "${args[$i]}" in
    -n) ;;
    -u) i=$((i+1)); runas="${args[$i]}" ;;
    *) break ;;
  esac
  i=$((i+1))
done
echo "SUDO runas=$runas"
exec "${args[@]:$i}"
EOF
chmod +x "$SB/bin/atrapa-akcja" "$SB/bin/sudo"

# konfiguracja piaskownicy na bazie przykladowej
cp "$KORZEN/serwer"/index.php "$KORZEN/serwer"/oauth.php "$KORZEN/serwer"/narzedzia.php "$SB/serwer/"
sed -e "s#/home/mcp/oauth.sqlite#$SB/oauth.sqlite#" \
    -e "s#/home/mcp/tokeny.json#$SB/tokeny.json#" \
    -e "s#/home/mcp/logs/mcp.log#$SB/logs/mcp.log#" \
    -e "s#'/usr/local/libexec/mcp-akcja'#'$SB/bin/atrapa-akcja'#" \
    -e "s#https://mcp.przyklad.pl#http://127.0.0.1:$PORT#" \
    "$KORZEN/serwer/konfiguracja.przyklad.php" > "$SB/serwer/konfiguracja.php"

# drugi zestaw: dziennik wskazuje POD plik zwykly, wiec zapis zawodzi takze rootowi
cp "$SB/serwer"/*.php "$SB/zepsuty/"
touch "$SB/zepsuty/zaslepka"
sed -i.bak "s#$SB/logs/mcp.log#$SB/zepsuty/zaslepka/mcp.log#" "$SB/zepsuty/konfiguracja.php"
rm -f "$SB/zepsuty/konfiguracja.php.bak"

php -l "$SB/serwer/konfiguracja.php" >/dev/null

# 1: przez index.php (tak jak nginx z try_files)   2: pliki wprost   3: zepsuty dziennik
PATH="$SB/bin:$PATH" php -S "127.0.0.1:$PORT"       -t "$SB/serwer"  "$SB/serwer/index.php"  >"$SB/logs/s1.log" 2>&1 & PID1=$!
PATH="$SB/bin:$PATH" php -S "127.0.0.1:$((PORT+1))" -t "$SB/serwer"                          >"$SB/logs/s2.log" 2>&1 & PID2=$!
PATH="$SB/bin:$PATH" php -S "127.0.0.1:$((PORT+2))" -t "$SB/zepsuty" "$SB/zepsuty/index.php" >"$SB/logs/s3.log" 2>&1 & PID3=$!

for i in $(seq 1 40); do
  curl -sS -o /dev/null "http://127.0.0.1:$PORT/.well-known/oauth-protected-resource" 2>/dev/null && break
  sleep 0.25
done

suma=0
for zestaw in proba-oauth.sh proba-poprawek.sh proba-przedwdrozeniowe.sh; do
  echo; echo "=================== $zestaw ==================="
  bash "$KORZEN/testy/$zestaw" || suma=1
done
# Osobno, bo nie dotykaja serwera HTTP: wlasny HOME, wlasne repozytorium gita, wlasne atrapy.
for zestaw in proba-akcja.sh proba-aktualizuj.sh proba-podlacz.sh; do
  echo; echo "=================== $zestaw ==================="
  bash "$KORZEN/testy/$zestaw" || suma=1
done

echo
[ $suma -eq 0 ] && echo "Wszystkie zestawy zdane." || echo "Sa niezdane proby."
exit $suma
