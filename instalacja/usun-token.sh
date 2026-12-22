#!/usr/bin/env bash
# Usuwa wpis z pliku tokenów, czyli odbiera dostęp. Działa natychmiast - uprawnienia
# sprawdzają się przy każdym żądaniu. Uruchamiać NA SERWERZE, z konta serwera MCP.
#
#   ./usun-token.sh "Jan Kowalski"
#   ./usun-token.sh --lista          # pokazuje, kto ma dostęp (bez tokenów)
set -eu

PLIK=${PLIK:-$HOME/tokeny.json}
NAZWA=${1:-}

[ -n "$NAZWA" ] || { echo 'Podaj nazwę albo --lista' >&2; exit 2; }
[ -f "$PLIK" ]  || { echo "Nie ma pliku $PLIK" >&2; exit 2; }

if [ "$NAZWA" = "--lista" ]; then
  php -r '
  $d = json_decode((string) file_get_contents($argv[1]), true) ?: [];
  printf("%-44s %-7s %-6s %s\n", "KTO", "ZAPIS", "LOGI", "STRONY");
  foreach ($d as $w) {
      if (!is_array($w)) { printf("%-44s %-7s %-6s %s\n", (string) $w, "tak", "tak", "wszystkie"); continue; }
      $s = $w["strony"] ?? "wszystkie";
      printf("%-44s %-7s %-6s %s\n", $w["opis"] ?? "?",
             ($w["zapis"] ?? false) ? "tak" : "nie",
             ($w["logi"]  ?? false) ? "tak" : "nie",
             is_array($s) ? implode(", ", $s) : $s);
  }' "$PLIK"
  exit 0
fi

cp -p "$PLIK" "$PLIK.przed-$(date +%Y%m%d-%H%M%S)"

php -r '
$plik = $argv[1]; $nazwa = $argv[2];
$d = json_decode((string) file_get_contents($plik), true);
if (!is_array($d)) { fwrite(STDERR, "Plik tokenow nie jest poprawnym JSON-em. Nic nie zmieniam.\n"); exit(3); }

$zostaje = [];
$usuniete = 0;
foreach ($d as $k => $w) {
    $opis = is_array($w) ? ($w["opis"] ?? "") : (string) $w;
    if ($opis === $nazwa) { $usuniete++; continue; }
    $zostaje[$k] = $w;
}
if ($usuniete === 0) {
    fwrite(STDERR, "Nie ma wpisu o nazwie \"$nazwa\". Nic nie zmieniam. Lista: ./usun-token.sh --lista\n");
    exit(4);
}
if (!$zostaje) {
    fwrite(STDERR, "To ostatni wpis - po usunieciu nikt nie wejdzie na serwer MCP, lacznie z Toba.\n");
    fwrite(STDERR, "Zaloz najpierw nowy token przez dodaj-token.sh.\n");
    exit(5);
}
file_put_contents($plik, json_encode($zostaje, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE));
chmod($plik, 0600);
echo "Usunieto wpisow: $usuniete ($nazwa)\n";
' "$PLIK" "$NAZWA"

echo "Dostep odebrany od zaraz. Zetony OAuth wydane tej osobie przestaja dzialac przy nastepnym zadaniu."
