<?php
declare(strict_types=1);

// Front controller serwera MCP.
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

function zapisz_log(array $konf, string $kto, string $co): void {
    @file_put_contents($konf['log'], sprintf("%s\t%s\t%s\n", gmdate('c'), $kto, $co),
                       FILE_APPEND | LOCK_EX);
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
            zapisz_log($konf, $kto, 'zgoda dla ' . $wniosek['klient']['nazwa']);
            $adres = $wniosek['powrot'] . (str_contains($wniosek['powrot'], '?') ? '&' : '?')
                   . http_build_query(['code' => $kod, 'state' => $wniosek['stan']]);
            header('Location: ' . $adres, true, 302);
            exit;
        }
        $blad = 'Ten token nie jest mi znany.';
        zapisz_log($konf, '(nieznany)', 'nieudana zgoda dla ' . $wniosek['klient']['nazwa']);
        usleep(400000); // odrobinę spowalnia zgadywanie
    }

    header('Content-Type: text/html; charset=utf-8');
    $ukryte = '';
    foreach (['client_id','redirect_uri','code_challenge','code_challenge_method','state',
              'response_type','scope'] as $p) {
        $ukryte .= sprintf('<input type="hidden" name="%s" value="%s">',
                           $p, htmlspecialchars((string) ($zrodlo[$p] ?? '')));
    }
    echo '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
       . '<title>Dostęp do serwera</title>'
       . '<div style="font:16px/1.5 system-ui;max-width:26em;margin:3em auto;padding:0 1em">'
       . '<h1 style="font-size:1.25em">Dostęp do serwera</h1><p>'
       . htmlspecialchars($wniosek['klient']['nazwa'])
       . ' prosi o dostęp do narzędzi serwera. Podaj swój token osobisty.</p>'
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
    json_wyjscie(['error' => 'invalid_token'], 401);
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
            'serverInfo' => ['name' => 'mcp-cloudpanel', 'version' => '1.0.0'],
            'instructions' => 'Narzędzia do obsługi serwera: stan stron, logi, '
                            . 'crony oraz wdrożenia i wycofania dla aplikacji z włączonym zapisem.',
        ]);
    case 'ping':
        $odp([]);
    case 'tools/list':
        $odp(['tools' => lista_narzedzi($konf)]);
    case 'tools/call':
        $nazwa = (string) ($param['name'] ?? '');
        $arg = (array) ($param['arguments'] ?? []);
        zapisz_log($konf, $kto, $nazwa . ' ' . json_encode($arg, JSON_UNESCAPED_UNICODE));
        try {
            $odp(['content' => [['type' => 'text', 'text' => wykonaj_narzedzie($konf, $nazwa, $arg)]]]);
        } catch (InvalidArgumentException $e) {
            $err(-32602, $e->getMessage());
        } catch (RuntimeException $e) {
            $odp(['content' => [['type' => 'text', 'text' => $e->getMessage()]], 'isError' => true]);
        }
    default:
        $err(-32601, "Nie znam metody '$nazwaMetody'.");
}
