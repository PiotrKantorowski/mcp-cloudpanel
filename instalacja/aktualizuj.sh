#!/usr/bin/env bash
# Aktualizacja serwera MCP na serwerze, po "git pull" w ~/apps/serwer-mcp.
# Uruchamiasz jako konto serwera MCP (to z prawem sudo), NIE jako root.
#
#   instalacja/aktualizuj.sh            instaluje nowy mcp-akcja, sprawdza sudoers
#   instalacja/aktualizuj.sh --sprawdz  tylko raportuje, niczego nie zmienia
#
# Kod PHP dziala prosto z katalogu repozytorium, wiec sam "git pull" go aktualizuje.
# Osobnej instalacji wymaga tylko mcp-akcja, bo lezy poza repozytorium i nalezy do roota.
#
# SUDOERS TEN SKRYPT CZYTA, ALE NIGDY NIE NADPISUJE. instalacja/sudoers.przyklad ma
# przykladowe nazwy kont; skopiowany na zywy serwer skasowalby prawdziwe listy i odcial
# serwer MCP od wszystkich stron. Brakujace wpisy skrypt pokazuje, a dopisujesz je sam.
set -euo pipefail

TU="$(cd "$(dirname "$0")" && pwd)"
ZRODLO="$TU/mcp-akcja"
CEL=/usr/local/libexec/mcp-akcja
SUDOERS=/etc/sudoers.d/mcp
SPRAWDZ=${1:-}

[ -r "$ZRODLO" ] || { echo "Nie widze $ZRODLO - uruchom to z katalogu repozytorium." >&2; exit 2; }
# Jako root pliki wyszlyby z wlasnoscia roota z pominieciem sudo, a sens tego podzialu polega
# na tym, ze konto serwera MCP samo nie moze nadpisac egzekutora. MCP_PROBA istnieje wylacznie
# dla testy/proba-aktualizuj.sh (w kontenerze nie ma zwyklego uzytkownika) i omija TYLKO to
# sprawdzenie - kontrola skladni, sum i nietykalnosc sudoers obowiazuja tak samo.
if [ "$(id -u)" -eq 0 ] && [ -z "${MCP_PROBA:-}" ]; then
  echo "Nie uruchamiaj tego jako root - ma dzialac z konta serwera MCP." >&2; exit 2
fi

echo "=== mcp-akcja ==="
bash -n "$ZRODLO" || { echo "Nowy mcp-akcja nie przechodzi kontroli skladni. Nic nie instaluje." >&2; exit 1; }
NOWA=$(sha256sum < "$ZRODLO" | cut -d' ' -f1)
OBECNA=$(sudo sha256sum "$CEL" 2>/dev/null | cut -d' ' -f1 || true)
echo "w repozytorium: $NOWA"
echo "na serwerze:    ${OBECNA:-(nie ma pliku)}"

if [ "$NOWA" = "$OBECNA" ]; then
  echo "Identyczny - nie ma czego instalowac."
elif [ "$SPRAWDZ" = "--sprawdz" ]; then
  echo "ROZNI SIE. (--sprawdz: nie instaluje)"
else
  # install -b zostawia kopie z tyldą; gdyby nowy egzekutor okazał sie wadliwy, jest do czego wrocic.
  sudo install -b -o root -g root -m 755 "$ZRODLO" "$CEL"
  PO=$(sudo sha256sum "$CEL" | cut -d' ' -f1)
  [ "$PO" = "$NOWA" ] || { echo "Suma po instalacji sie nie zgadza ($PO)." >&2; exit 1; }
  echo "Zainstalowany. Poprzedni zostal jako $CEL~"
fi

# Wlascicielem musi byc root, a konto serwera MCP nie moze miec zapisu: gdyby moglo nadpisac
# egzekutora, podzial na trzy poziomy uprawnien bylby ozdoba (README, sekcja Instalacja).
PRAWA=$(sudo stat -c '%U:%G %a' "$CEL" 2>/dev/null || echo "?")
echo "wlasciciel i prawa: $PRAWA"
[ "$PRAWA" = "root:root 755" ] || echo "UWAGA: powinno byc 'root:root 755'. Popraw, zanim pojdziesz dalej."

echo
echo "=== $SUDOERS ==="
if ! sudo test -r "$SUDOERS"; then
  echo "Nie ma $SUDOERS. Zaloz go wedlug instalacja/sudoers.przyklad (README, krok 2)."
  exit 1
fi
sudo visudo -c -f "$SUDOERS" >/dev/null && echo "skladnia: parsed OK" \
  || { echo "SKLADNIA NIEPOPRAWNA - napraw przez 'sudo visudo -f $SUDOERS'." >&2; exit 1; }

# Narzedzia poziomu ODCZYT musza byc wymienione z nazwy. Poziom ZAPIS obejmuje goly
# /usr/local/libexec/mcp-akcja, a taki wpis w sudoers dopuszcza dowolne argumenty,
# wiec nowe akcje zapisu nie wymagaja tam zmiany.
BRAKI=()
for a in status crony bateria podglad_wdrozenia; do
  sudo grep -q "mcp-akcja $a " "$SUDOERS" || BRAKI+=("$a")
done

if [ ${#BRAKI[@]} -eq 0 ]; then
  echo "poziom ODCZYT: komplet (status, crony, bateria, podglad_wdrozenia)"
else
  echo
  echo "BRAKUJE w MCP_ODCZYT: ${BRAKI[*]}"
  echo
  echo "Serwer MCP wpusci te narzedzia, a sudo je odrzuci - blad bedzie mylacy."
  echo "Dopisz do Cmnd_Alias MCP_ODCZYT w $SUDOERS (sudo visudo -f $SUDOERS):"
  echo
  for a in "${BRAKI[@]}"; do echo "                        $CEL $a *, \\"; done
  echo
  echo "Ostatnia pozycja listy nie moze konczyc sie przecinkiem ani ukosnikiem."
  exit 1
fi

echo
echo "Gotowe. Sprawdz jeszcze reguly: sudo -l -U \$(id -un)"
echo "Nastepny krok: przygotuj_paczke przez MCP. Dopiero po nim tag prod-* i wdroz."
