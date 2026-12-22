<?php
declare(strict_types=1);

// Wersje protokołu MCP, które ten serwer rozumie. Pierwsza jest domyślna.
const WERSJE_PROTOKOLU = ['2025-06-18', '2025-03-26', '2024-11-05'];

// Akcje tylko do odczytu wolno wywołać na każdej stronie.
// Akcje zapisujące - wyłącznie tam, gdzie konfiguracja ma 'zapis' => true.
const AKCJE_ZAPISU = ['wdroz', 'cofnij', 'purge'];

function lista_narzedzi(array $konf): array {
    $domeny = array_keys($konf['strony']);
    $zapisywalne = array_keys(array_filter($konf['strony'], fn($s) => $s['zapis']));

    $domena = fn(array $dozwolone) => [
        'type' => 'string', 'enum' => array_values($dozwolone),
        'description' => 'Domena strony.',
    ];

    return [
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
                'domena' => $domena($domeny),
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
            'description' => 'Czyści pamięć podręczną Varnisha dla strony. '
                           . 'Pamięci Cloudflare to nie dotyczy.',
            'inputSchema' => ['type' => 'object', 'required' => ['domena'],
                'properties' => ['domena' => $domena($zapisywalne)]],
        ],
    ];
}

function wykonaj_narzedzie(array $konf, string $nazwa, array $arg): string {
    if ($nazwa === 'strony') {
        $w = sprintf("%-42s %-34s %-5s %-10s %s\n", 'DOMENA', 'UŻYTKOWNIK', 'PHP', 'RODZAJ', 'ZAPIS');
        foreach ($konf['strony'] as $d => $s) {
            $w .= sprintf("%-42s %-34s %-5s %-10s %s\n",
                $d, $s['uzytkownik'], $s['php'], $s['rodzaj'], $s['zapis'] ? 'tak' : 'nie');
        }
        return $w;
    }

    $domena = (string) ($arg['domena'] ?? '');
    if (!isset($konf['strony'][$domena])) {
        throw new InvalidArgumentException("Nie znam strony '$domena'. Wywołaj narzędzie strony.");
    }
    $strona = $konf['strony'][$domena];

    if (in_array($nazwa, AKCJE_ZAPISU, true) && !$strona['zapis']) {
        throw new InvalidArgumentException(
            "Strona $domena ma wyłączony zapis. Włącza się go w konfiguracji serwera MCP, "
            . "nie stąd." . ($strona['rodzaj'] === 'wordpress'
                ? ' To WordPress - aktualizuje się go z panelu WordPressa, nie tagiem gita.' : '')
        );
    }

    $dodatkowy = match ($nazwa) {
        'logi'  => ($arg['rodzaj'] ?? 'laravel') . ':' . (string) (int) ($arg['linie'] ?? 50),
        'wdroz' => (string) ($arg['tag'] ?? ''),
        default => '',
    };

    if ($nazwa === 'wdroz' && $dodatkowy !== '' && !preg_match('/^prod-[0-9A-Za-z._-]+$/', $dodatkowy)) {
        throw new InvalidArgumentException("Tag '$dodatkowy' nie wygląda na tag wdrożeniowy prod-*.");
    }
    if ($nazwa === 'logi' && !in_array($arg['rodzaj'] ?? 'laravel', ['laravel','nginx','php','wdrozenia'], true)) {
        throw new InvalidArgumentException('Nieznany rodzaj logu.');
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
