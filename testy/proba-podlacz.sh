#!/usr/bin/env bash
# Proby instalacja/podlacz-strone.sh. sudo, ssh-keyscan i siec sa atrapami; git i ssh-keygen prawdziwe.
set -uo pipefail
KORZEN=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ok=0; zle=0
spr() { if [[ "$3" == *"$2"* ]]; then echo "  OK   $1"; ok=$((ok+1));
        else echo "  BLAD $1"; echo "        oczekiwano: $2"; echo "        otrzymano : ${3:0:500}"; zle=$((zle+1)); fi; }
command -v ssh-keygen >/dev/null || { echo "Brakuje ssh-keygen (openssh-client) - zestaw pominiety."; exit 1; }
P=$(mktemp -d -t podlacz-XXXXXX); trap 'rm -rf "$P"' EXIT
# Konfiguracja gita z otoczenia (np. url.insteadOf) nie moze zmieniac wyniku.
unset GIT_CONFIG_COUNT; export GIT_CONFIG_GLOBAL=/dev/null
export P HOME="$P/dom" SUDOERS="$P/sudoers"; mkdir -p "$HOME" "$P/bin"
git init -q --bare -b main "$P/zdalne.git"; git clone -q "$P/zdalne.git" "$P/zrodlo" 2>/dev/null
git -C "$P/zrodlo" -c user.name=x -c user.email=x@x.pl commit -q --allow-empty -m start; git -C "$P/zrodlo" push -q origin HEAD:main
JA=$(id -un)
cat > "$P/bin/sudo" <<'S'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do case "$1" in -n|-H) shift ;; -u) shift 2 ;; *) break ;; esac; done
[ "${1:-}" = sudo ] && { shift; while [ $# -gt 0 ]; do case "$1" in -n) shift ;; -u) shift 2 ;; *) break ;; esac; done; }
case "${1:-}" in */mcp-akcja) shift; echo "$*" >> "$P/wywolania"; cat "$P/odpowiedz"; exit 1 ;; esac
exec "$@"
S
# Kazdy adres github.com prowadzi do repozytorium na dysku; bez pliku KLUCZ_DODANY zdalne odmawia.
cat > "$P/bin/ssh" <<'S'
#!/usr/bin/env bash
[ -f "$P/KLUCZ_DODANY" ] || { echo "Permission denied (publickey)." >&2; exit 255; }
exec git-upload-pack "$P/zdalne.git"
S
cat > "$P/bin/ssh-keyscan" <<'S'
#!/usr/bin/env bash
cat "$P/klucz-githuba"
S
chmod +x "$P/bin/"*; export PATH="$P/bin:$PATH"
echo "I'm sorry $JA. I'm afraid I can't do that" > "$P/odpowiedz"; echo "Runas_Alias STRONY_ZAPIS = inne" > "$SUDOERS"
u() { bash "$KORZEN/instalacja/podlacz-strone.sh" "$JA" "$JA" sklep.przyklad.pl firma/sklep 2>&1; }

ssh-keygen -q -t ed25519 -N "" -f "$P/podszywka"; echo "github.com $(cut -d' ' -f1,2 "$P/podszywka.pub")" > "$P/klucz-githuba"
W=$(u); spr "podstawiony klucz GitHuba przerywa" "sie nie zgadza" "$W"
spr "i nie trafia do known_hosts" "brak" "$([ -s "$HOME/.ssh/known_hosts" ] && echo jest || echo brak)"
echo "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl" > "$P/klucz-githuba"
W=$(u); KOD=$?; spr "bez klucza na GitHubie mowi, gdzie go dodac" "firma/sklep/settings/keys/new" "$W"
spr "wypisuje klucz publiczny" "ssh-ed25519 AAAA" "$W"; spr "osobny kod wyjscia" 3 "$KOD"
PUB=$(cat "$HOME/.ssh/wydania_ed25519.pub"); touch "$P/KLUCZ_DODANY"
W=$(u); KOD=$?; spr "zaklada kopie robocza" "Zalozona: $HOME/warsztat/sklep.przyklad.pl" "$W"
spr "brak uprawnien nazwany wprost" "sudo NIE przepuszcza zapisu" "$W"
spr "podaje obecny wpis" "STRONY_ZAPIS = inne" "$W"; spr "kod 5" 5 "$KOD"
spr "sudoers nietkniety" "Runas_Alias STRONY_ZAPIS = inne" "$(cat "$SUDOERS")"
spr "origin idzie przez alias z kluczem" "github-wydania-sklep.przyklad.pl" "$(git -C "$HOME/warsztat/sklep.przyklad.pl" remote get-url origin)"
echo "Niedozwolony tag." > "$P/odpowiedz"
W=$(u); KOD=$?; spr "komplet" "Gotowe" "$W"; spr "kod 0" 0 "$KOD"; spr "druga kopia nie powstaje" "Jest: " "$W"
spr "klucz ten sam po ponowieniu" "$PUB" "$(cat "$HOME/.ssh/wydania_ed25519.pub")"
spr "jeden wpis w ssh config" 1 "$(grep -c '^Host ' "$HOME/.ssh/config")"
spr "proba uprawnien nigdy nie niesie tagu prod-*" "czysto" "$(grep -q prod- "$P/wywolania" && echo prod || echo czysto)"
spr "zla nazwa repozytorium odrzucona" "wlasciciel/nazwa" "$(bash "$KORZEN/instalacja/podlacz-strone.sh" "$JA" "$JA" a.pl 'x/y;id' 2>&1)"
echo; echo "RAZEM: $ok zdane, $zle niezdane"; [ "$zle" -eq 0 ]
