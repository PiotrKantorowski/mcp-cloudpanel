#!/usr/bin/env bash
# Zakłada token osobisty z uprawnieniami i dopisuje go do pliku tokenów.
# Uruchamiać NA SERWERZE, z konta serwera MCP. Token wypisuje RAZ.
#
#   ./dodaj-token.sh "Jan Kowalski"                               # pełne prawa
#   ./dodaj-token.sh "Jan Kowalski" odczyt                        # wszystkie strony, bez zapisu i logów
#   ./dodaj-token.sh "Jan Kowalski" wdrozenia sklep.przyklad.pl
#   ./dodaj-token.sh "Jan Kowalski" odczyt sklep.przyklad.pl,blog.przyklad.pl
#
# Gdy token ma nie przechodzic przez Twoje rece: ta osoba generuje go u siebie,
# przysyla sam skrot SHA-256, a Ty dopisujesz wpis bez znajomosci tokenu:
#   SKROT=<64 znaki hex> ./dodaj-token.sh "Jan Kowalski" wdrozenia sklep.przyklad.pl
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

# SKROT podany z zewnatrz: token wygenerowala ta osoba u siebie i nigdy go tu nie ma.
WLASNY_SKROT=${SKROT:-}
if [ -n "$WLASNY_SKROT" ]; then
  WLASNY_SKROT=$(printf '%s' "$WLASNY_SKROT" | tr 'A-F' 'a-f')
  case "$WLASNY_SKROT" in
    *[!0-9a-f]* | "") echo "SKROT ma byc 64 znakami szesnastkowymi. Dostalem cos innego." >&2; exit 2 ;;
  esac
  [ "${#WLASNY_SKROT}" -eq 64 ] || {
    echo "SKROT ma miec 64 znaki, ma ${#WLASNY_SKROT}. To nie jest SHA-256." >&2; exit 2; }
  TOKEN=""
else
  TOKEN=$(openssl rand -base64 48 | tr -dc A-Za-z0-9 | head -c 40)
fi

php -r '
$plik = $argv[1]; $nazwa = $argv[2]; $tryb = $argv[3]; $strony = $argv[4];
$token = $argv[5]; $wlasny = $argv[6] ?? "";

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

$klucz = $wlasny !== "" ? $wlasny : hash("sha256", $token);
if (isset($d[$klucz])) {
    fwrite(STDERR, "Ten skrot juz jest w pliku - ta osoba ma juz dostep pod inna nazwa.\n");
    exit(6);
}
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
' "$PLIK" "$NAZWA" "$TRYB" "$STRONY" "$TOKEN" "$WLASNY_SKROT"

echo
if [ -n "$WLASNY_SKROT" ]; then
  echo "Token zostal u tej osoby - tutaj go nie ma i nie da sie go odtworzyc."
  echo "Jesli logowanie odbije sie komunikatem o nieznanym tokenie, przyslala zly skrot."
else
  echo "TOKEN (widoczny tylko teraz, zapisz w menedzerze hasel):"
  echo "  $TOKEN"
fi
echo
echo "Odebranie dostepu: ./usun-token.sh \"$NAZWA\""
