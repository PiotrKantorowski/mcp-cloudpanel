<?php
declare(strict_types=1);

// Front controller serwera MCP kancelarii.
//   POST /mcp          - protokół MCP (JSON-RPC 2.0)
//   GET|POST /authorize - zgoda użytkownika
//   POST /token, /register
//   GET  /.well-known/oauth-authorization-server, /.well-known/oauth-protected-resource

$konf = require __DIR__ . '/konfiguracja.php';
require __DIR__ . '/oauth.php';
require __DIR__ . '/narzedzia.php';

header('X-Content-Type-Options: nosniff');
header('Cache-Control: no-store');
header('Referrer-Policy: no-referrer');

$sciezka = '/' . trim(parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '', '/');
$metoda  = $_SERVER['REQUEST_METHOD'] ?? 'GET';

// Nic nie ma prawa wyjść na zewnątrz jako goły błąd PHP: ani treść wyjątku,
// ani ścieżka na dysku. Szczegóły idą do logu błędów serwera.
set_exception_handler(function (Throwable $e) use ($sciezka): void {
    error_log('serwer-mcp: ' . $e->getMessage() . ' @ ' . $e->getFile() . ':' . $e->getLine());
    http_response_code(500);
    if ($sciezka === '/mcp') {
        header('Content-Type: application/json; charset=utf-8');
        echo json_encode(['jsonrpc' => '2.0', 'id' => null,
            'error' => ['code' => -32603, 'message' => 'Błąd po stronie serwera. Szczegóły w logu.']],
            JSON_UNESCAPED_UNICODE);
        return;
    }
    // Klient OAuth czyta JSON, nie HTML. Bez tego awaria na /register albo /token
    // wygląda u niego jak "rejestracja nie działa", bez żadnej wskazówki dlaczego.
    if ($sciezka === '/register' || $sciezka === '/token') {
        header('Content-Type: application/json; charset=utf-8');
        echo json_encode(['error' => 'server_error',
            'error_description' => 'Blad po stronie serwera. Szczegoly w logu bledow PHP '
                                 . '(czesta przyczyna: open_basedir albo brak praw do pliku bazy).'],
            JSON_UNESCAPED_UNICODE);
        return;
    }
    header('Content-Type: text/html; charset=utf-8');
    echo '<!doctype html><meta charset="utf-8"><title>Błąd</title>'
       . '<p style="font:16px system-ui;max-width:34em;margin:4em auto">'
       . 'Serwer nie mógł obsłużyć tego żądania. Szczegóły zapisano w logu błędów.</p>';
});

function json_wyjscie(array $dane, int $kod = 200): never {
    http_response_code($kod);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode($dane, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function cialo_json(): array {
    $s = (string) file_get_contents('php://input');
    return json_decode($s, true) ?: [];
}

/**
 * Dziennik jest obietnicą wobec kancelarii, nie udogodnieniem. Jeśli wpis nie
 * przechodzi, akcja ma się nie wykonać - lepiej odmowa niż działanie bez śladu.
 */
function zapisz_log(array $konf, string $kto, string $co): void {
    $katalog = dirname($konf['log']);
    if (!is_dir($katalog)) { @mkdir($katalog, 0700, true); }

    $ip = (string) ($_SERVER['REMOTE_ADDR'] ?? '-');
    $podane = (string) ($_SERVER['HTTP_CF_CONNECTING_IP'] ?? $_SERVER['HTTP_X_FORWARDED_FOR'] ?? '');
    if ($podane !== '') {
        // Nagłówek od klienta, nie od sieci - zapisujemy, ale nie udajemy, że to fakt.
        $ip .= ' (podane: ' . substr((string) preg_replace('/[^0-9a-fA-F.:, ]/', '', $podane), 0, 60) . ')';
    }

    $wiersz = sprintf("%s\t%s\t%s\t%s\n", gmdate('c'), $ip, $kto, $co);
    if (@file_put_contents($konf['log'], $wiersz, FILE_APPEND | LOCK_EX) === false) {
        throw new RuntimeException(
            'Nie mogę dopisać do dziennika ' . $konf['log'] . '. Odmawiam wykonania akcji, '
            . 'bo zostałaby bez śladu. Sprawdź, czy katalog istnieje i czy konto ma do niego zapis.');
    }
}

// --- odkrywanie -------------------------------------------------------------

if ($sciezka === '/.well-known/oauth-protected-resource'
 || $sciezka === '/.well-known/oauth-protected-resource/mcp') {
    json_wyjscie(metadane_zasobu($konf));
}
if ($sciezka === '/.well-known/oauth-authorization-server'
 || $sciezka === '/.well-known/openid-configuration') {
    json_wyjscie(metadane_serwera($konf));
}

// --- rejestracja klienta ----------------------------------------------------

if ($sciezka === '/register' && $metoda === 'POST') {
    try {
        json_wyjscie(rejestruj_klienta($konf, cialo_json()), 201);
    } catch (InvalidArgumentException $e) {
        json_wyjscie(['error' => 'invalid_client_metadata',
                      'error_description' => $e->getMessage()], 400);
    }
}

// --- zgoda ------------------------------------------------------------------

if ($sciezka === '/authorize') {
    $zrodlo = $metoda === 'POST' ? $_POST : $_GET;
    try {
        $wniosek = sprawdz_wniosek($konf, $zrodlo);
    } catch (InvalidArgumentException $e) {
        http_response_code(400);
        header('Content-Type: text/html; charset=utf-8');
        echo '<!doctype html><meta charset="utf-8"><title>Błąd</title>'
           . '<p style="font:16px system-ui;max-width:34em;margin:4em auto">'
           . htmlspecialchars($e->getMessage()) . '</p>';
        exit;
    }

    $blad = '';
    if ($metoda === 'POST') {
        $kto = tozsamosc_z_tokenu($konf, (string) ($_POST['token'] ?? ''));
        if ($kto !== null) {
            $kod = wydaj_kod($konf, $wniosek, $kto);
            zapisz_log($konf, $kto,
                'zgoda dla ' . $wniosek['klient']['nazwa'] . ' -> ' . $wniosek['powrot']);
            $adres = $wniosek['powrot'] . (str_contains($wniosek['powrot'], '?') ? '&' : '?')
                   . http_build_query(['code' => $kod, 'state' => $wniosek['stan']]);
            header('Location: ' . $adres, true, 302);
            exit;
        }
        $blad = 'Ten token nie jest mi znany.';
        zapisz_log($konf, '(nieznany)',
            'nieudana zgoda dla ' . $wniosek['klient']['nazwa'] . ' -> ' . $wniosek['powrot']);
        usleep(400000); // odrobinę spowalnia zgadywanie
    }

    header('Content-Type: text/html; charset=utf-8');
    $ukryte = '';
    foreach (['client_id','redirect_uri','code_challenge','code_challenge_method','state',
              'response_type','scope'] as $p) {
        $wartosc = $zrodlo[$p] ?? '';
        $ukryte .= sprintf('<input type="hidden" name="%s" value="%s">',
                           $p, htmlspecialchars(is_string($wartosc) ? $wartosc : ''));
    }
    echo '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
       . '<title>Dostęp do serwera kancelarii</title>'
       . '<div style="font:16px/1.5 system-ui;max-width:26em;margin:3em auto;padding:0 1em">'
       . '<h1 style="font-size:1.25em">Dostęp do serwera kancelarii</h1><p>'
       . '<b>' . htmlspecialchars(mb_substr($wniosek['klient']['nazwa'], 0, 120)) . '</b>'
       . ' prosi o dostęp do narzędzi serwera, w tym do wdrożeń.</p>'
       . '<p style="background:#f4f4f4;border-left:3px solid #999;padding:.7em 1em;margin:1em 0">'
       . 'Po zatwierdzeniu dostęp trafi pod adres:<br><b style="word-break:break-all">'
       . htmlspecialchars($wniosek['powrot']) . '</b><br>'
       . '<span style="color:#555">Nazwę powyżej podaje sam program, który prosi o dostęp. '
       . 'Wiarygodny jest wyłącznie ten adres. Jeśli go nie rozpoznajesz - zamknij tę stronę.</span></p>'
       . '<p>Podaj swój token osobisty.</p>'
       . ($blad ? '<p style="color:#b00">' . htmlspecialchars($blad) . '</p>' : '')
       . '<form method="post">' . $ukryte
       . '<input type="password" name="token" autocomplete="off" autofocus required '
       . 'style="width:100%;padding:.6em;font:inherit;border:1px solid #999;border-radius:6px">'
       . '<button style="margin-top:1em;padding:.6em 1.2em;font:inherit;border:0;'
       . 'border-radius:6px;background:#111;color:#fff">Zezwól</button></form></div>';
    exit;
}

// --- wymiana na żetony ------------------------------------------------------

if ($sciezka === '/token' && $metoda === 'POST') {
    try {
        json_wyjscie(wymien($konf, $_POST));
    } catch (InvalidArgumentException $e) {
        json_wyjscie(['error' => 'invalid_grant', 'error_description' => $e->getMessage()], 400);
    }
}

// --- MCP --------------------------------------------------------------------

if ($sciezka !== '/mcp') {
    json_wyjscie(['error' => 'not_found'], 404);
}

$naglowek = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
if ($naglowek === '' && function_exists('apache_request_headers')) {
    $naglowek = apache_request_headers()['Authorization'] ?? '';
}
$kto = kto_pyta($konf, $naglowek);

if ($kto === null) {
    // Ten nagłówek mówi klientowi, gdzie szukać serwera autoryzacji.
    header(sprintf('WWW-Authenticate: Bearer resource_metadata="%s/.well-known/oauth-protected-resource"',
                   adres_bazowy($konf)));

    // Brak nagłówka to zupełnie inna usterka niż zły żeton, a bez rozróżnienia
    // obie wyglądają tak samo i szuka się nie tam. PHP-FPM bywa, że nie dostaje
    // Authorization, bo nginx go nie przekazuje - to jedna linia w vhoście.
    if ($naglowek === '') {
        json_wyjscie([
            'error' => 'invalid_request',
            'error_description' => 'Zadanie nie mialo naglowka Authorization. Jesli klient go wyslal, '
                                 . 'to nginx nie przekazuje go do PHP-FPM: dodaj do vhosta '
                                 . 'fastcgi_param HTTP_AUTHORIZATION $http_authorization; (README, punkt 4).',
        ], 401);
    }

    json_wyjscie(['error' => 'invalid_token',
                  'error_description' => 'Naglowek Authorization dotarl, ale ten zeton nie jest znany '
                                       . 'albo wygasl. Nginx przekazuje naglowek poprawnie.'], 401);
}

if ($metoda !== 'POST') {
    header('Allow: POST');
    json_wyjscie(['error' => 'Tylko POST.'], 405);
}

$zadanie = cialo_json();
$nazwaMetody = (string) ($zadanie['method'] ?? '');
$id = $zadanie['id'] ?? null;
$param = (array) ($zadanie['params'] ?? []);

if ($id === null && str_starts_with($nazwaMetody, 'notifications/')) {
    http_response_code(202);
    exit;
}

$odp = fn(array $r) => json_wyjscie(['jsonrpc' => '2.0', 'id' => $id, 'result' => $r]);
$err = fn(int $k, string $t) => json_wyjscie(
    ['jsonrpc' => '2.0', 'id' => $id, 'error' => ['code' => $k, 'message' => $t]]);

switch ($nazwaMetody) {
    case 'initialize':
        $odp([
            'protocolVersion' => in_array($param['protocolVersion'] ?? '', WERSJE_PROTOKOLU, true)
                ? $param['protocolVersion'] : WERSJE_PROTOKOLU[0],
            'capabilities' => ['tools' => ['listChanged' => false]],
            'serverInfo' => ['name' => 'serwer-kancelarii', 'version' => '1.0.0'],
            'instructions' => 'Narzędzia do obsługi serwera kancelarii: stan stron, logi, '
                            . 'crony oraz wdrożenia i wycofania dla aplikacji z włączonym zapisem.',
        ]);
    case 'ping':
        $odp([]);
    case 'tools/list':
        $odp(['tools' => lista_narzedzi($konf, uprawnienia_tozsamosci($konf, $kto))]);
    case 'tools/call':
        $nazwa = (string) ($param['name'] ?? '');
        $arg = (array) ($param['arguments'] ?? []);
        try {
            zapisz_log($konf, $kto, $nazwa . ' ' . json_encode($arg, JSON_UNESCAPED_UNICODE));
            $odp(['content' => [['type' => 'text', 'text' => wykonaj_narzedzie($konf, $nazwa, $arg, uprawnienia_tozsamosci($konf, $kto))]]]);
        } catch (InvalidArgumentException $e) {
            $err(-32602, $e->getMessage());
        } catch (RuntimeException $e) {
            $odp(['content' => [['type' => 'text', 'text' => $e->getMessage()]], 'isError' => true]);
        }
    default:
        $err(-32601, "Nie znam metody '$nazwaMetody'.");
}
