#!/usr/bin/env bash
# Podlacza strone pod wydania z rozmowy: kopia robocza z kluczem do GitHuba i uprawnienia zapisu.
# Uruchamiasz NA SERWERZE z konta administracyjnego (root albo pelne sudo), po aktualizuj.sh.
#
#   instalacja/podlacz-strone.sh <konto-mcp> <konto-strony> <domena> <wlasciciel/repozytorium>
#
# Mozna uruchamiac wielokrotnie: robi tylko to, czego brakuje. Niczego nie wdraza.
# /etc/sudoers.d CZYTA, ale NIE ZMIENIA (jak aktualizuj.sh) - brakujacy wpis podaje do wklejenia.
# Plik z innej sciezki: SUDOERS=/etc/sudoers.d/nazwa
set -euo pipefail

MCP=${1:-}; KONTO=${2:-}; DOMENA=${3:-}; REPO=${4:-}
SUDOERS=${SUDOERS:-/etc/sudoers.d/mcp}
AKCJA=/usr/local/libexec/mcp-akcja
# Odcisk klucza ed25519 GitHuba: docs.github.com, "GitHub's SSH key fingerprints".
ODCISK_GITHUBA='SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU'

blad() { echo "BLAD: $*" >&2; exit 1; }
[ -n "$REPO" ] || { sed -n '2,10p' "$0" >&2; exit 2; }
for k in "$MCP" "$KONTO"; do [[ "$k" =~ ^[a-z_][a-z0-9_-]*$ ]] || blad "niedozwolona nazwa konta: $k"; done
[[ "$DOMENA" =~ ^[a-z0-9.-]+$ && "$DOMENA" != *..* && "$DOMENA" != .* ]] || blad "niedozwolona domena: $DOMENA"
[[ "$REPO" =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9._-]+$ ]] || blad "repozytorium podaj jako wlasciciel/nazwa"
[ "$(id -u)" -eq 0 ] || sudo -n true 2>/dev/null || blad "to konto nie ma sudo. Uruchom 'sudo -v' albo skrypt jako root."
id "$MCP" >/dev/null 2>&1 || blad "nie ma konta $MCP"
id "$KONTO" >/dev/null 2>&1 || blad "nie ma konta $KONTO"

# Wszystko w katalogu domowym strony robi konto strony, nie root - inaczej git i composer zostawilyby pliki roota.
strona() { sudo -u "$KONTO" -H bash -c 'cd "$HOME" && '"$1" _ "${@:2}"; }

echo "=== 1. Klucz do GitHuba ==="
strona '
  set -e; umask 077; mkdir -p .ssh; k=.ssh/wydania_ed25519
  [ -f "$k" ] || ssh-keygen -q -t ed25519 -N "" -C "wydania $1" -f "$k"
  if ! ssh-keygen -F github.com -f .ssh/known_hosts >/dev/null 2>&1; then
    n=$(mktemp); ssh-keyscan -t ed25519 github.com > "$n" 2>/dev/null || true
    o=$(ssh-keygen -lf "$n" 2>/dev/null | cut -d" " -f2)
    [ "$o" = "$2" ] || { rm -f "$n"; echo "Klucz serwera GitHuba sie nie zgadza (${o:-brak odpowiedzi}). Przerywam." >&2; exit 1; }
    cat "$n" >> .ssh/known_hosts; rm -f "$n"
  fi' "$DOMENA" "$ODCISK_GITHUBA"

GIT_SSH='ssh -i $HOME/.ssh/wydania_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes'
if ! strona "GIT_SSH_COMMAND=\"$GIT_SSH\" git ls-remote \"git@github.com:\$1.git\" HEAD >/dev/null 2>&1" "$REPO"; then
  echo "GitHub jeszcze nie zna tego klucza. Dodaj go i uruchom skrypt ponownie:"
  echo "  https://github.com/$REPO/settings/keys/new   (zaznacz: Allow write access)"
  echo
  strona 'cat .ssh/wydania_ed25519.pub'
  echo
  echo "Ten klucz moze wysylac takze galezie, nie tylko tagi (README, oznacz)."
  exit 3
fi
echo "Polaczenie z $REPO dziala. Prawa zapisu pokaze dopiero pierwszy tag."

echo; echo "=== 2. Kopia robocza ==="
strona '
  set -e; w="${MCP_WARSZTAT:-$HOME/warsztat}/$1"
  if [ -d "$w/.git" ]; then echo "Jest: $w"
  else mkdir -p "$(dirname "$w")"; GIT_SSH_COMMAND="'"$GIT_SSH"'" git clone --quiet "git@github.com:$2.git" "$w"; echo "Zalozona: $w"; fi
  # mcp-akcja ustawia wlasne GIT_SSH_COMMAND, wiec klucz musi wynikac z ~/.ssh/config, a nie ze zmiennej.
  a="github-wydania-$1"
  grep -qxF "Host $a" .ssh/config 2>/dev/null || printf "\nHost %s\n  HostName github.com\n  HostKeyAlias github.com\n  User git\n  IdentityFile ~/.ssh/wydania_ed25519\n  IdentitiesOnly yes\n" "$a" >> .ssh/config
  chmod 600 .ssh/config
  git -C "$w" remote set-url origin "git@$a:$2.git"
  git -C "$w" fetch --quiet --tags origin && echo "Pobieranie tagow dziala."' "$DOMENA" "$REPO"
strona 'for p in "$HOME/node/bin/npm" "$(command -v npm)"; do [ -x "$p" ] && { echo "npm: $p"; exit 0; }; done
  echo "UWAGA: brak npm na koncie $(id -un). Bez niego przygotuj_paczke odmowi, gdy repozytorium ma package.json."'

echo; echo "=== 3. Uprawnienia zapisu ==="
# Prawdziwa proba tej samej drogi, ktora idzie serwer MCP. Tag "proba" nie pasuje do prod-*, wiec wykonawca
# konczy sie na sprawdzeniu nazwy, zanim cokolwiek zrobi. Liczy sie to, czy sudo w ogole go wpuscilo.
W=$(sudo -u "$MCP" sudo -n -u "$KONTO" "$AKCJA" wdroz "$DOMENA" proba 2>&1 || true)
case "$W" in
  *"Niedozwolony tag"*) echo "sudo przepuszcza zapis dla $KONTO." ;;
  *"nie jest podpięta pod wdrożenia"*) echo "sudo przepuszcza zapis, ale aplikacja nie ma deploy/wdroz.sh."; exit 4 ;;
  *)
    echo "sudo NIE przepuszcza zapisu. Odpowiedz: ${W:0:200}"
    echo
    if sudo test -r "$SUDOERS"; then
      echo "Teraz w $SUDOERS:"; sudo grep -nE 'STRONY_ZAPIS|MCP_ZAPIS' "$SUDOERS" || echo "  (brak wpisow STRONY_ZAPIS i MCP_ZAPIS)"
    else
      echo "Nie ma $SUDOERS. Wlasciwy plik znajdziesz tak: sudo grep -l mcp-akcja /etc/sudoers.d/*"
    fi
    echo
    echo "Otworz: sudo visudo -f $SUDOERS"
    echo "i dopisz $KONTO po przecinku do wiersza 'Runas_Alias STRONY_ZAPIS = ...'."
    echo "Jesli wierszy zapisu nie ma wcale, dodaj wszystkie trzy:"
    echo "  Runas_Alias STRONY_ZAPIS = $KONTO"
    echo "  Cmnd_Alias MCP_ZAPIS = $AKCJA"
    echo "  $MCP ALL=(STRONY_ZAPIS) NOPASSWD: MCP_ZAPIS"
    echo "Potem uruchom ten skrypt ponownie."
    exit 5 ;;
esac

echo
echo "Gotowe. W Claude odlacz i podlacz konektor, zeby pojawily sie nowe narzedzia."
echo "Kolejnosc wydania: oznacz, podglad_wdrozenia, przygotuj_paczke, wdroz."
