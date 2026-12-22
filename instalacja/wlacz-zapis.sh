#!/usr/bin/env bash
# Włącza zapis (wdrożenia) i podgląd logów dla wskazanej domeny w konfiguracji
# serwera MCP. Uruchamiać NA SERWERZE, z konta serwera MCP.
#
#   ./wlacz-zapis.sh sklep.przyklad.pl            # zapis + logi
#   ./wlacz-zapis.sh sklep.przyklad.pl zapis      # sam zapis
#   ./wlacz-zapis.sh sklep.przyklad.pl logi       # same logi
#   ./wlacz-zapis.sh --stan                       # tylko pokaz, nic nie zmieniaj
#
# Wylaczanie - te same tryby z przedrostkiem:
#   ./wlacz-zapis.sh sklep.przyklad.pl bez-zapisu
#   ./wlacz-zapis.sh sklep.przyklad.pl bez-logow
#   ./wlacz-zapis.sh sklep.przyklad.pl bez-niczego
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

php -r '
$plik = $argv[1]; $domena = $argv[2]; $co = $argv[3];
$s = file_get_contents($plik);
$d = preg_quote($domena, "/");

if (!preg_match("/\x27" . $d . "\x27\s*=>\s*\[/", $s)) {
    fwrite(STDERR, "Nie znalazlem domeny $domena w konfiguracji.\n");
    exit(3);
}
$znane = ["zapis", "logi", "oba", "bez-zapisu", "bez-logow", "bez-niczego"];
if (!in_array($co, $znane, true)) {
    fwrite(STDERR, "Nieznany tryb \"$co\". Uzyj: " . implode(", ", $znane) . ".\n");
    exit(6);
}
$wlacz = !str_starts_with($co, "bez-");
$cel   = $wlacz ? "true" : "false";
$zrodlo = $wlacz ? "false" : "true";
$rusz = match ($co) {
    "zapis", "bez-zapisu"  => ["zapis"],
    "logi",  "bez-logow"   => ["logi"],
    default                => ["zapis", "logi"],
};

$zmian = 0;
foreach ($rusz as $klucz) {
    if (preg_match("/\x27" . $d . "\x27[^\]]*?\x27" . $klucz . "\x27\s*=>\s*" . $zrodlo . "/", $s)) {
        $s = preg_replace("/(\x27" . $d . "\x27[^\]]*?)\x27" . $klucz . "\x27\s*=>\s*" . $zrodlo . "/",
                          "$1\x27" . $klucz . "\x27 => " . $cel, $s, 1, $n);
        $zmian += $n;
    } elseif (!preg_match("/\x27" . $d . "\x27[^\]]*?\x27" . $klucz . "\x27/", $s)) {
        // klucza w ogole nie ma - dopisujemy tylko wtedy, gdy wlaczamy
        if ($wlacz) {
            $s = preg_replace("/(\x27" . $d . "\x27[^\]]*?)\]/",
                              "$1, \x27" . $klucz . "\x27 => true]", $s, 1, $n);
            $zmian += $n;
        }
    }
}
file_put_contents($plik, $s);
echo "Zmian w pliku: $zmian\n";
' "$KONF" "$DOMENA" "$CO"

if cmp -s "$KONF" "$KOPIA"; then
  rm -f "$KOPIA"                      # nic sie nie zmienilo - kopia tylko by smiecila
else
  echo "Kopia przed zmiana: $KOPIA"
fi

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
