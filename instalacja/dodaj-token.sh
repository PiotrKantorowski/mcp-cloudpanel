#!/usr/bin/env bash
# Zakłada token osobisty z uprawnieniami i dopisuje go do pliku tokenów.
# Uruchamiać NA SERWERZE, z konta serwera MCP. Token wypisuje RAZ.
#
#   ./dodaj-token.sh "Jan Kowalski"                               # pełne prawa
#   ./dodaj-token.sh "Jan Kowalski" odczyt                        # wszystkie strony, bez zapisu i logów
#   ./dodaj-token.sh "Jan Kowalski" wdrozenia sklep.przyklad.pl
#   ./dodaj-token.sh "Jan Kowalski" odczyt sklep.przyklad.pl,blog.przyklad.pl
#
# Tryby: pelne | odczyt | wdrozenia (zapis + logi) | logi (same logi)
# Lista stron pominięta = wszystkie z konfiguracji.
set -eu

PLIK=${PLIK:-$HOME/tokeny.json}
NAZWA=${1:-}
TRYB=${2:-pelne}
STRONY=${3:-}

[ -n "$NAZWA" ] || { echo 'Podaj nazwę, np. ./dodaj-token.sh "Jan Kowalski" odczyt' >&2; exit 2; }

if [ -f "$PLIK" ]; then
  cp -p "$PLIK" "$PLIK.przed-$(date +%Y%m%d-%H%M%S)"
else
  echo '{}' > "$PLIK"; chmod 600 "$PLIK"
fi

TOKEN=$(openssl rand -base64 48 | tr -dc A-Za-z0-9 | head -c 40)

php -r '
$plik = $argv[1]; $nazwa = $argv[2]; $tryb = $argv[3]; $strony = $argv[4]; $token = $argv[5];

$d = json_decode((string) @file_get_contents($plik), true);
if (!is_array($d)) { fwrite(STDERR, "Plik tokenow nie jest poprawnym JSON-em. Nic nie zmieniam.\n"); exit(3); }

foreach ($d as $wpis) {
    $opis = is_array($wpis) ? ($wpis["opis"] ?? "") : (string) $wpis;
    if ($opis === $nazwa) {
        fwrite(STDERR, "Ktos juz nazywa sie \"$nazwa\". Nazwy musza byc rozne - serwer po nich rozpoznaje uprawnienia.\n");
        exit(4);
    }
}

$prawa = match ($tryb) {
    "pelne"     => null,
    "odczyt"    => ["zapis" => false, "logi" => false],
    "wdrozenia" => ["zapis" => true,  "logi" => true],
    "logi"      => ["zapis" => false, "logi" => true],
    default     => "zly-tryb",
};
if ($prawa === "zly-tryb") {
    fwrite(STDERR, "Nieznany tryb \"$tryb\". Uzyj: pelne, odczyt, wdrozenia albo logi.\n");
    exit(5);
}

$klucz = hash("sha256", $token);
if ($prawa === null && $strony === "") {
    $d[$klucz] = $nazwa;                       // stary, najprostszy zapis
} else {
    $wpis = ["opis" => $nazwa];
    if ($strony !== "") { $wpis["strony"] = array_values(array_filter(array_map("trim", explode(",", $strony)))); }
    $wpis += $prawa ?? ["zapis" => true, "logi" => true];
    $d[$klucz] = $wpis;
}
file_put_contents($plik, json_encode($d, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE));
chmod($plik, 0600);
echo "Dopisano: $nazwa (tryb: $tryb" . ($strony !== "" ? ", strony: $strony" : ", wszystkie strony") . ")\n";
' "$PLIK" "$NAZWA" "$TRYB" "$STRONY" "$TOKEN"

echo
echo "TOKEN (widoczny tylko teraz, zapisz w menedzerze hasel):"
echo "  $TOKEN"
echo
echo "Odebranie dostepu: usun wpis o tej nazwie z $PLIK"
