<?php
declare(strict_types=1);

// Wersje protokołu MCP, które ten serwer rozumie. Pierwsza jest domyślna.
const WERSJE_PROTOKOLU = ['2025-06-18', '2025-03-26', '2024-11-05'];

// Akcje tylko do odczytu wolno wywołać na każdej stronie.
// Akcje zapisujące - wyłącznie tam, gdzie konfiguracja ma 'zapis' => true.
const AKCJE_ZAPISU = ['wdroz', 'cofnij', 'purge'];

// Pełna lista narzędzi. Nazwa spoza niej nie ma prawa dojść do sudo - inaczej
// każda akcja dopisana kiedyś do mcp-akcja staje się od razu wywoływalna z sieci,
// i to z pominięciem sprawdzenia 'zapis'.
const NARZEDZIA = ['strony', 'status', 'logi', 'crony', 'wdroz', 'cofnij', 'purge'];
const RODZAJE_LOGU = ['laravel', 'nginx', 'php', 'wdrozenia'];

// Czy ta osoba w ogóle widzi tę stronę.
function wolno_strone(array $upr, string $domena): bool {
    return $upr['strony'] === '*' || in_array($domena, $upr['strony'], true);
}

function lista_narzedzi(array $konf, array $upr): array {
    // Osoba widzi przecięcie dwóch list: co dopuszcza konfiguracja strony i co wolno jej samej.
    $jej = fn(array $d) => array_values(array_filter($d, fn($x) => wolno_strone($upr, $x)));

    $domeny = $jej(array_keys($konf['strony']));
    $zapisywalne = $upr['zapis']
        ? $jej(array_keys(array_filter($konf['strony'], fn($s) => $s['zapis'])))
        : [];
    // Logi mogą zawierać dane klientów, więc są wyłączone, dopóki strona nie ma 'logi' => true.
    $logowalne = $upr['logi']
        ? $jej(array_keys(array_filter($konf['strony'], fn($s) => $s['logi'] ?? false)))
        : [];

    $domena = fn(array $dozwolone) => [
        'type' => 'string', 'enum' => array_values($dozwolone),
        'description' => 'Domena strony.',
    ];

    $narzedzia = [
        [
            'name' => 'strony',
            'description' => 'Wypisuje strony na serwerze: użytkownika, wersję PHP, rodzaj '
                           . 'aplikacji i to, czy wolno na niej wdrażać.',
            'inputSchema' => ['type' => 'object', 'properties' => (object) []],
        ],
        [
            'name' => 'status',
            'description' => 'Stan strony: wdrożona wersja z pliku RELEASE, kod odpowiedzi '
                           . 'HTTP sprawdzony lokalnie z pominięciem Cloudflare, zajętość dysku.',
            'inputSchema' => ['type' => 'object', 'required' => ['domena'],
                'properties' => ['domena' => $domena($domeny)]],
        ],
        [
            'name' => 'logi',
            'description' => 'Ostatnie wiersze logu. Czas w logach Laravela jest w UTC, '
                           . 'czyli o godzinę wcześniejszy niż polski.',
            'inputSchema' => ['type' => 'object', 'required' => ['domena'], 'properties' => [
                'domena' => $domena($logowalne),
                'rodzaj' => ['type' => 'string', 'enum' => ['laravel', 'nginx', 'php', 'wdrozenia'],
                             'description' => 'Który log. Domyślnie laravel.'],
                'linie'  => ['type' => 'integer', 'minimum' => 1, 'maximum' => 200,
                             'description' => 'Ile ostatnich wierszy. Domyślnie 50.'],
            ]],
        ],
        [
            'name' => 'crony',
            'description' => 'Zadania cron strony tak, jak je widzi system '
                           . '(/etc/cron.d/<użytkownik>), wraz z czasem ostatniego uruchomienia.',
            'inputSchema' => ['type' => 'object', 'required' => ['domena'],
                'properties' => ['domena' => $domena($domeny)]],
        ],
        [
            'name' => 'wdroz',
            'description' => 'Wdraża zatwierdzony tag. Robi kopię przed, a przy błędzie na '
                           . 'dowolnym kroku sam przywraca stan sprzed wdrożenia.',
            'inputSchema' => ['type' => 'object', 'required' => ['domena'], 'properties' => [
                'domena' => $domena($zapisywalne),
                'tag'    => ['type' => 'string', 'pattern' => '^prod-[0-9A-Za-z._-]+$',
                             'description' => 'Który tag wdrożyć. Pominięty: najnowszy prod-*.'],
            ]],
        ],
        [
            'name' => 'cofnij',
            'description' => 'Przywraca stan sprzed ostatniego wdrożenia, razem z bazą.',
            'inputSchema' => ['type' => 'object', 'required' => ['domena'],
                'properties' => ['domena' => $domena($zapisywalne)]],
        ],
        [
            'name' => 'purge',
            'description' => 'Czyści pamięć podręczną Varnisha tej jednej strony '
                           . '(żądanie PURGE do Varnisha na 127.0.0.1:6081). '
                           . 'Pamięci Cloudflare to nie dotyczy.',
            'inputSchema' => ['type' => 'object', 'required' => ['domena'],
                'properties' => ['domena' => $domena($zapisywalne)]],
        ],
    ];

    // Narzędzie bez żadnej strony znika z listy: pusty enum to niepoprawny schemat.
    return array_values(array_filter($narzedzia,
        fn($n) => (((array) $n['inputSchema']['properties'])['domena']['enum'] ?? null) !== []));
}

function wykonaj_narzedzie(array $konf, string $nazwa, array $arg, array $upr): string {
    if (!in_array($nazwa, NARZEDZIA, true)) {
        throw new InvalidArgumentException("Nie znam narzędzia '$nazwa'.");
    }

    if ($nazwa === 'strony') {
        // Kolumny ZAPIS i LOGI mówią, co wolno TOBIE, a nie co dopuszcza sama konfiguracja -
        // inaczej widziałbyś 'tak' przy stronie, na której i tak dostaniesz odmowę.
        $w = sprintf("%-42s %-34s %-5s %-10s %-5s %s\n",
                     'DOMENA', 'UŻYTKOWNIK', 'PHP', 'RODZAJ', 'ZAPIS', 'LOGI');
        foreach ($konf['strony'] as $d => $s) {
            if (!wolno_strone($upr, $d)) continue;
            $w .= sprintf("%-42s %-34s %-5s %-10s %-5s %s\n", $d, $s['uzytkownik'], $s['php'], $s['rodzaj'],
                ($s['zapis'] && $upr['zapis']) ? 'tak' : 'nie',
                (($s['logi'] ?? false) && $upr['logi']) ? 'tak' : 'nie');
        }
        return $w;
    }

    $domena = (string) ($arg['domena'] ?? '');
    // Strona spoza uprawnień tej osoby odpowiada tak samo jak nieistniejąca: inaczej
    // odmowa sama w sobie zdradzałaby, że taka strona na serwerze jest.
    if (!isset($konf['strony'][$domena]) || !wolno_strone($upr, $domena)) {
        throw new InvalidArgumentException("Nie znam strony '$domena'. Wywołaj narzędzie strony.");
    }
    $strona = $konf['strony'][$domena];

    if (in_array($nazwa, AKCJE_ZAPISU, true) && !$upr['zapis']) {
        throw new InvalidArgumentException(
            "Nie masz prawa zapisu. Nadaje się je we wpisie osoby w pliku tokenów serwera MCP.");
    }

    if ($nazwa === 'logi' && !$upr['logi']) {
        throw new InvalidArgumentException(
            'Nie masz prawa podglądu logów. Nadaje się je we wpisie osoby w pliku tokenów serwera MCP.');
    }

    if (in_array($nazwa, AKCJE_ZAPISU, true) && !$strona['zapis']) {
        throw new InvalidArgumentException(
            "Strona $domena ma wyłączony zapis. Włącza się go w konfiguracji serwera MCP, "
            . "nie stąd." . ($strona['rodzaj'] === 'wordpress'
                ? ' To WordPress - aktualizuje się go z panelu WordPressa, nie tagiem gita.' : '')
        );
    }

    if ($nazwa === 'logi' && !($strona['logi'] ?? false)) {
        throw new InvalidArgumentException(
            "Strona $domena ma wyłączone logi, bo mogą zawierać dane klientów. "
            . 'Włącza się je w konfiguracji serwera MCP, nie stąd.');
    }

    // Sprawdzamy przed sklejeniem argumentu, nie po - inaczej tablica w 'rodzaj'
    // najpierw zamienia się po cichu w napis "Array".
    if ($nazwa === 'logi' && !in_array($arg['rodzaj'] ?? 'laravel', RODZAJE_LOGU, true)) {
        throw new InvalidArgumentException('Nieznany rodzaj logu.');
    }
    if ($nazwa === 'wdroz' && isset($arg['tag']) && !is_string($arg['tag'])) {
        throw new InvalidArgumentException('Tag ma być napisem.');
    }

    $dodatkowy = match ($nazwa) {
        // Zakres z opisu narzędzia egzekwujemy tutaj, a nie dopiero w wykonawcy.
        'logi'  => ($arg['rodzaj'] ?? 'laravel') . ':' . max(1, min(200, (int) ($arg['linie'] ?? 50))),
        'wdroz' => (string) ($arg['tag'] ?? ''),
        default => '',
    };

    if ($nazwa === 'wdroz' && $dodatkowy !== '' && !preg_match('/^prod-[0-9A-Za-z._-]+$/', $dodatkowy)) {
        throw new InvalidArgumentException("Tag '$dodatkowy' nie wygląda na tag wdrożeniowy prod-*.");
    }

    $polecenie = sprintf('sudo -n -u %s %s %s %s %s 2>&1',
        escapeshellarg($strona['uzytkownik']),
        escapeshellarg($konf['wykonawca']),
        escapeshellarg($nazwa),
        escapeshellarg($domena),
        escapeshellarg($dodatkowy));

    $wyjscie = [];
    $kod = 0;
    exec($polecenie, $wyjscie, $kod);
    $tresc = trim(implode("\n", $wyjscie));

    if ($kod !== 0) {
        throw new RuntimeException("Polecenie zakończyło się kodem $kod.\n\n" . $tresc);
    }
    return $tresc === '' ? '(brak wyniku)' : $tresc;
}
