#!/usr/bin/env bash
# Włącza zapis (wdrożenia) i podgląd logów dla wskazanej domeny w konfiguracji
# serwera MCP. Uruchamiać NA SERWERZE, z konta serwera MCP.
#
#   ./wlacz-zapis.sh sklep.przyklad.pl            # zapis + logi
#   ./wlacz-zapis.sh sklep.przyklad.pl zapis      # sam zapis
#   ./wlacz-zapis.sh sklep.przyklad.pl logi       # same logi
#   ./wlacz-zapis.sh --stan                       # tylko pokaz, nic nie zmieniaj
#
# Robi kopię przed zmianą i cofa ją, gdyby plik przestał być poprawnym PHP.
set -eu

KONF=${KONF:-$HOME/apps/serwer-mcp/serwer/konfiguracja.php}
DOMENA=${1:-}
CO=${2:-oba}

[ -f "$KONF" ] || { echo "Nie ma pliku $KONF. Ustaw KONF=/sciezka/do/konfiguracja.php" >&2; exit 2; }

# Podglad bez zmieniania czegokolwiek. Osobny tryb, bo to samo przez grep w jednej
# linii polecenia przez ssh konczy sie walka z cudzyslowami.
if [ "${DOMENA:-}" = "--stan" ]; then
  php -r '
  $k = require $argv[1];
  printf("%-44s %-7s %-6s %s\n", "STRONA", "ZAPIS", "LOGI", "KONTO");
  $z = 0; $l = 0;
  foreach ($k["strony"] as $d => $s) {
      $zz = !empty($s["zapis"]); $ll = !empty($s["logi"]);
      $z += $zz; $l += $ll;
      printf("%-44s %-7s %-6s %s\n", $d, $zz ? "tak" : "nie", $ll ? "tak" : "nie", $s["uzytkownik"]);
  }
  printf("\nStron: %d, z zapisem: %d, z logami: %d\n", count($k["strony"]), $z, $l);
  ' "$KONF"
  exit 0
fi

[ -n "$DOMENA" ] || { echo "Podaj domenę, np. sklep.przyklad.pl, albo --stan" >&2; exit 2; }

# Kopia NIE może leżeć obok konfiguracji: katalog serwer/ jest katalogiem strony,
# a nazwa z końcówką .przed-... nie jest PHP, więc nginx oddałby ją jako zwykły tekst
# razem z mapą stron, nazwami kont i ścieżką do pliku tokenów.
KATALOG_KOPII=${KATALOG_KOPII:-$HOME/kopie-konfiguracji}
mkdir -p "$KATALOG_KOPII"
chmod 700 "$KATALOG_KOPII"
KOPIA="$KATALOG_KOPII/konfiguracja.php.przed-$(date +%Y%m%d-%H%M%S)"
cp -p "$KONF" "$KOPIA"
echo "Kopia: $KOPIA"

php -r '
$plik = $argv[1]; $domena = $argv[2]; $co = $argv[3];
$s = file_get_contents($plik);
$d = preg_quote($domena, "/");

if (!preg_match("/\x27" . $d . "\x27\s*=>\s*\[/", $s)) {
    fwrite(STDERR, "Nie znalazlem domeny $domena w konfiguracji.\n");
    exit(3);
}
$zmian = 0;
if ($co === "zapis" || $co === "oba") {
    $s = preg_replace("/(\x27" . $d . "\x27[^\]]*?)\x27zapis\x27\s*=>\s*false/",
                      "$1\x27zapis\x27 => true", $s, 1, $n);
    $zmian += $n;
}
if ($co === "logi" || $co === "oba") {
    if (preg_match("/\x27" . $d . "\x27[^\]]*?\x27logi\x27\s*=>\s*false/", $s)) {
        $s = preg_replace("/(\x27" . $d . "\x27[^\]]*?)\x27logi\x27\s*=>\s*false/",
                          "$1\x27logi\x27 => true", $s, 1, $n);
        $zmian += $n;
    } elseif (!preg_match("/\x27" . $d . "\x27[^\]]*?\x27logi\x27/", $s)) {
        $s = preg_replace("/(\x27" . $d . "\x27[^\]]*?)\]/", "$1, \x27logi\x27 => true]", $s, 1, $n);
        $zmian += $n;
    }
}
file_put_contents($plik, $s);
echo "Zmian w pliku: $zmian\n";
' "$KONF" "$DOMENA" "$CO"

if ! php -l "$KONF" > /dev/null 2>&1; then
  cp -p "$KOPIA" "$KONF"
  echo "Plik przestal byc poprawnym PHP - przywrocilem kopie. Nic nie zmieniono." >&2
  exit 1
fi

echo
echo "Stan po zmianie:"
grep -n "'$DOMENA'" "$KONF" || true
echo
echo "Nowe narzedzia pojawia sie, gdy klient odswiezy liste (tools/list)."
echo "W Claude: odlacz i podlacz konektor albo zacznij nowa rozmowe."
