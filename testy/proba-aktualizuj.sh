#!/usr/bin/env bash
# Proby instalacja/aktualizuj.sh. Atrapa sudo przekierowuje wszystko do piaskownicy,
# wiec zaden prawdziwy /usr/local/libexec ani /etc/sudoers.d nie jest dotykany.
set -uo pipefail
KORZEN=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ok=0; zle=0
spr() { if [[ "$3" == *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
        else echo "  BLAD $1"; echo "        oczekiwano: $2"; echo "        otrzymano : ${3:0:400}"; zle=$((zle+1)); fi; }
PIASEK=$(mktemp -d -t aktualizuj-XXXXXX); trap 'rm -rf "$PIASEK"' EXIT

przygotuj() {
  rm -rf "${PIASEK:?}/udaj"
  export UDAJ="$PIASEK/udaj"
  mkdir -p "$UDAJ/bin" "$UDAJ/usr/local/libexec" "$UDAJ/etc/sudoers.d" "$UDAJ/repo/instalacja"
  cp "$KORZEN/instalacja/aktualizuj.sh" "$UDAJ/repo/instalacja/"
  cp "$KORZEN/instalacja/mcp-akcja"     "$UDAJ/repo/instalacja/"
  # Atrapa sudo: podmienia sciezki absolutne na piaskownicowe i udaje visudo.
  cat > "$UDAJ/bin/sudo" <<'EOF'
#!/usr/bin/env bash
args=(); for a in "$@"; do
  case "$a" in
    /usr/local/libexec/*|/etc/sudoers.d/*) args+=("$UDAJ$a") ;;
    *) args+=("$a") ;;
  esac
done
if [ "${args[0]}" = "visudo" ]; then
  for a in "${args[@]}"; do plik=$a; done
  grep -q "ZEPSUTE" "$plik" && { echo "parse error" >&2; exit 1; }
  exit 0
fi
exec "${args[@]}"
EOF
  chmod +x "$UDAJ/bin/sudo"; export PATH="$UDAJ/bin:$PATH"
  cp "$KORZEN/instalacja/sudoers.przyklad" "$UDAJ/etc/sudoers.d/mcp"
}
uruchom() { (cd "$UDAJ/repo" && bash instalacja/aktualizuj.sh "$@" 2>&1); }

echo "--- pierwsza instalacja ---"
przygotuj
W=$(uruchom)
spr "widzi brak pliku na serwerze" "(nie ma pliku)" "$W"
spr "instaluje"                    "Zainstalowany"  "$W"
spr "plik jest na miejscu"         "jest" "$([ -f "$UDAJ/usr/local/libexec/mcp-akcja" ] && echo jest || echo brak)"
spr "tresc zgodna ze zrodlem"      "" "$(diff -q "$KORZEN/instalacja/mcp-akcja" "$UDAJ/usr/local/libexec/mcp-akcja" 2>&1)"
spr "sudoers ma komplet ODCZYTU"   "poziom ODCZYT: komplet" "$W"
spr "kieruje do nastepnego kroku"  "przygotuj_paczke" "$W"

echo "--- powtorzenie nic nie robi ---"
W=$(uruchom)
spr "rozpoznaje identyczny plik" "nie ma czego instalowac" "$W"

echo "--- --sprawdz ---"
echo "# stara wersja" > "$UDAJ/usr/local/libexec/mcp-akcja"
W=$(uruchom --sprawdz)
spr "--sprawdz widzi roznice"       "ROZNI SIE" "$W"
spr "--sprawdz niczego nie zmienia" "stara wersja" "$(cat "$UDAJ/usr/local/libexec/mcp-akcja")"
W=$(uruchom)
spr "bez --sprawdz instaluje"       "Zainstalowany" "$W"
spr "zostawia kopie poprzedniej"    "stara wersja"  "$(cat "$UDAJ/usr/local/libexec/mcp-akcja~" 2>/dev/null || echo brak)"

echo "--- sudoers bez nowych narzedzi ---"
przygotuj
# sudoers sprzed tej zmiany: tylko status i crony w poziomie ODCZYT
cat > "$UDAJ/etc/sudoers.d/mcp" <<'EOF'
Cmnd_Alias MCP_ODCZYT = /usr/local/libexec/mcp-akcja status *, \
                        /usr/local/libexec/mcp-akcja crony *
Cmnd_Alias MCP_ZAPIS = /usr/local/libexec/mcp-akcja
EOF
W=$(uruchom)
spr "wylapuje brak bateria"               "bateria" "$W"
spr "wylapuje brak podglad_wdrozenia"     "podglad_wdrozenia" "$W"
spr "tlumaczy, czemu to grozne"           "sudo je odrzuci" "$W"
spr "podaje gotowy wiersz do wklejenia"   "/usr/local/libexec/mcp-akcja bateria *" "$W"
spr "ostrzega o przecinku na koncu"       "nie moze konczyc sie przecinkiem" "$W"
spr "konczy bledem, a nie cisza"          "1" "$(uruchom >/dev/null 2>&1; echo $?)"
spr "NIE nadpisal sudoers"                "nie ma" "$(grep -q 'przyklad-sklep' "$UDAJ/etc/sudoers.d/mcp" && echo nadpisal || echo "nie ma")"

echo "--- konto administracyjne kontra konto MCP ---"
# Dawniej skrypt odmawial rootowi i kazal isc z konta MCP. To bylo odwrotnie niz trzeba:
# konto MCP ma sudo celowo waskie i tego zadania nie wykona.
przygotuj
W=$(uruchom --sprawdz)
spr "root jest w porzadku"  "=== mcp-akcja ===" "$W"

# Konto bez sudo bez hasla: atrapa odmawia "sudo -n".
przygotuj
cat > "$UDAJ/bin/sudo" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-n" ] && exit 1
exit 1
EOF
chmod +x "$UDAJ/bin/sudo"
W=$( (cd "$UDAJ/repo" && su_udaje=1 bash -c 'id() { [ "$1" = "-u" ] && echo 1000 || echo probny; }; export -f id; bash instalacja/aktualizuj.sh --sprawdz' ) 2>&1 || true)
spr "konto bez sudo dostaje jasny powod" "nie ma sudo bez hasla" "$W"
spr "i wskazanie, gdzie to sprawdzic"    "sudo -l -U" "$W"
spr "a nie kaze isc z konta MCP"         "nie ma" \
  "$(printf '%s' "$W" | grep -qi "z konta serwera MCP" && echo "jest" || echo "nie ma")"

echo "--- sudoers z bledem skladni ---"
przygotuj; echo "ZEPSUTE" >> "$UDAJ/etc/sudoers.d/mcp"
spr "nie przechodzi dalej przy zlej skladni" "SKLADNIA NIEPOPRAWNA" "$(uruchom)"

echo "--- brak sudoers ---"
przygotuj; rm -f "$UDAJ/etc/sudoers.d/mcp"
spr "mowi, ze trzeba go zalozyc" "Zaloz go wedlug" "$(uruchom)"

echo "--- zepsuty nowy mcp-akcja ---"
przygotuj; echo "if then fi fi" > "$UDAJ/repo/instalacja/mcp-akcja"
W=$(uruchom)
spr "nie instaluje wadliwego egzekutora" "Nic nie instaluje" "$W"
spr "stary zostaje nietkniety"           "nie ma" "$([ -e "$UDAJ/usr/local/libexec/mcp-akcja" ] && echo jest || echo "nie ma")"

echo; echo "RAZEM: $ok zdane, $zle niezdane"
[ "$zle" -eq 0 ]
