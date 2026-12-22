<?php
declare(strict_types=1);

// OAuth 2.1 dla klientów MCP: odkrywanie, rejestracja klienta, kod autoryzacyjny
// z PKCE, odświeżanie. Tożsamość potwierdza się osobistym tokenem z ~/tokeny.json -
// dzięki temu nie ma tu drugiej bazy haseł do pilnowania.

function baza(array $konf): PDO {
    $nowa = !is_file($konf['baza']);
    $pdo = new PDO('sqlite:' . $konf['baza'], null, null, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
    ]);
    // Baza trzyma skróty żetonów. Nikt poza kontem strony nie ma prawa jej czytać.
    if ($nowa) { @chmod($konf['baza'], 0600); }
    $pdo->exec('PRAGMA journal_mode=WAL');
    $pdo->exec('CREATE TABLE IF NOT EXISTS klienci (
        client_id TEXT PRIMARY KEY, nazwa TEXT, adresy_powrotu TEXT, utworzony INTEGER)');
    $pdo->exec('CREATE TABLE IF NOT EXISTS kody (
        skrot TEXT PRIMARY KEY, client_id TEXT, adres_powrotu TEXT,
        wyzwanie TEXT, tozsamosc TEXT, wygasa INTEGER)');
    $pdo->exec('CREATE TABLE IF NOT EXISTS zetony (
        skrot TEXT PRIMARY KEY, rodzaj TEXT, client_id TEXT,
        tozsamosc TEXT, wygasa INTEGER)');
    $pdo->exec('CREATE INDEX IF NOT EXISTS zetony_wygasa ON zetony (wygasa)');
    // Sprzątanie przy okazji - osobny cron na to szkoda.
    $pdo->exec('DELETE FROM kody WHERE wygasa < ' . time());
    $pdo->exec('DELETE FROM zetony WHERE wygasa < ' . time());
    // Klient, przez którego w ciągu doby nikt nie przeszedł ekranu zgody, jest
    // martwy: /register jest otwarty, więc bez tego zbierają się tu wszystkie
    // próbne rejestracje. Klientów z żywym żetonem albo świeżym kodem nie ruszamy.
    $pdo->exec('DELETE FROM klienci WHERE utworzony < ' . (time() - 86400) . '
        AND client_id NOT IN (SELECT client_id FROM zetony)
        AND client_id NOT IN (SELECT client_id FROM kody)');
    return $pdo;
}

function losowy(int $bajtow = 32): string {
    return rtrim(strtr(base64_encode(random_bytes($bajtow)), '+/', '-_'), '=');
}

function skrot(string $s): string { return hash('sha256', $s); }

function adres_bazowy(array $konf): string { return rtrim($konf['adres'], '/'); }

/** Czy ten osobisty token kogoś oznacza? Zwraca opis albo null. */
function tozsamosc_z_tokenu(array $konf, string $token): ?string {
    if ($token === '' || !is_readable($konf['plik_tokenow'])) return null;
    $lista = json_decode((string) file_get_contents($konf['plik_tokenow']), true) ?: [];
    $szukany = skrot($token);
    foreach ($lista as $s => $wpis) {
        if (!hash_equals((string) $s, $szukany)) continue;
        // Wpis bywa samą nazwą albo tablicą z uprawnieniami - tożsamością jest nazwa.
        $opis = is_array($wpis) ? (string) ($wpis['opis'] ?? '') : (string) $wpis;
        return $opis === '' ? null : $opis;
    }
    return null;
}

/** Kto stoi za tym nagłówkiem Authorization? Przyjmuje zeton OAuth albo osobisty token. */
// Co wolno tej osobie. Wpis w pliku tokenów bywa dwojaki:
//   "skrót": "Piotr"                                   - stary zapis, pełne prawa
//   "skrót": {"opis": "...", "strony": [...], ...}      - prawa wypisane wprost
// Uprawnienia osoby nigdy niczego nie dodają ponad konfigurację stron - zawężają ją.
function uprawnienia_tozsamosci(array $konf, string $tozsamosc): array {
    $lista = json_decode((string) @file_get_contents($konf['plik_tokenow']), true) ?: [];
    $znaleziony = null;
    $ile = 0;
    foreach ($lista as $wpis) {
        $opis = is_array($wpis) ? (string) ($wpis['opis'] ?? '') : (string) $wpis;
        if ($opis === $tozsamosc) { $ile++; $znaleziony = $wpis; }
    }
    if ($ile > 1) {
        throw new RuntimeException("W pliku tokenów jest $ile wpisów nazwanych '$tozsamosc'. "
            . 'Nazwy muszą być różne, bo po nich rozpoznaję, komu co wolno. Odmawiam wykonania akcji.');
    }
    if ($znaleziony === null) {
        throw new RuntimeException("Nie znam już tożsamości '$tozsamosc' - wpis zniknął z pliku tokenów. "
            . 'Zaloguj się ponownie.');
    }
    // Stary zapis: sama nazwa. Tyle praw, ile daje konfiguracja stron.
    if (!is_array($znaleziony)) {
        return ['strony' => '*', 'zapis' => true, 'logi' => true];
    }
    $strony = $znaleziony['strony'] ?? '*';
    if (is_array($strony)) {
        $strony = array_values(array_filter(array_map('strval', $strony), fn($d) => $d !== ''));
    } elseif ($strony !== '*') {
        $strony = [];
    }
    return [
        'strony' => $strony,
        'zapis'  => (bool) ($znaleziony['zapis'] ?? false),
        'logi'   => (bool) ($znaleziony['logi'] ?? false),
    ];
}

function kto_pyta(array $konf, string $naglowek): ?string {
    if (!preg_match('/^Bearer\s+(\S+)$/i', $naglowek, $m)) return null;
    $token = $m[1];

    $w = baza($konf)->prepare(
        'SELECT tozsamosc FROM zetony WHERE skrot = ? AND rodzaj = ? AND wygasa > ?');
    $w->execute([skrot($token), 'dostep', time()]);
    if ($wiersz = $w->fetch()) return $wiersz['tozsamosc'];

    // Osobisty token działa też wprost - wygodne przy sprawdzaniu curlem, ale to
    // poświadczenie bezterminowe i bez rotacji. Po zakończeniu konfiguracji warto
    // przestawić 'token_osobisty_jako_bearer' na false i zostawić samo OAuth.
    if (($konf['token_osobisty_jako_bearer'] ?? true) !== true) return null;
    return tozsamosc_z_tokenu($konf, $token);
}

// --- odkrywanie -------------------------------------------------------------

function metadane_zasobu(array $konf): array {
    return [
        'resource' => adres_bazowy($konf) . '/mcp',
        'authorization_servers' => [adres_bazowy($konf)],
        'bearer_methods_supported' => ['header'],
    ];
}

function metadane_serwera(array $konf): array {
    $b = adres_bazowy($konf);
    return [
        'issuer' => $b,
        'authorization_endpoint' => "$b/authorize",
        'token_endpoint' => "$b/token",
        'registration_endpoint' => "$b/register",
        'response_types_supported' => ['code'],
        'grant_types_supported' => ['authorization_code', 'refresh_token'],
        'code_challenge_methods_supported' => ['S256'],
        'token_endpoint_auth_methods_supported' => ['none'],
    ];
}

// --- rejestracja klienta (RFC 7591) ----------------------------------------

/**
 * /register jest otwarty - tego wymaga RFC 7591 i klienci MCP. Otwarty nie znaczy
 * jednak nielimitowany: bez tego dowolny przechodzień zapisuje bazę do woli.
 */
function ogranicz_rejestracje(PDO $pdo): void {
    $ile = (int) $pdo->query(
        'SELECT count(*) FROM klienci WHERE utworzony > ' . (time() - 3600))->fetchColumn();
    if ($ile >= 20) {
        throw new InvalidArgumentException(
            'Za dużo rejestracji w ciągu godziny. Spróbuj później.');
    }
}

function rejestruj_klienta(array $konf, array $dane): array {
    $adresy = array_values(array_filter(
        (array) ($dane['redirect_uris'] ?? []),
        fn($a) => is_string($a) && preg_match('#^https://#i', $a)
    ));
    if (!$adresy) {
        throw new InvalidArgumentException('Potrzebuję przynajmniej jednego adresu powrotu na https.');
    }
    if (count($adresy) > 10) {
        throw new InvalidArgumentException('Najwyżej dziesięć adresów powrotu.');
    }
    foreach ($adresy as $a) {
        if (strlen($a) > 512) {
            throw new InvalidArgumentException('Adres powrotu jest za długi.');
        }
    }

    $nazwa = $dane['client_name'] ?? 'klient MCP';
    $nazwa = is_string($nazwa) ? mb_substr($nazwa, 0, 120) : 'klient MCP';

    $pdo = baza($konf);
    ogranicz_rejestracje($pdo);

    $id = 'kli_' . losowy(16);
    $w = $pdo->prepare(
        'INSERT INTO klienci (client_id, nazwa, adresy_powrotu, utworzony) VALUES (?,?,?,?)');
    $w->execute([$id, $nazwa, json_encode($adresy), time()]);

    return [
        'client_id' => $id,
        'client_name' => $nazwa,
        'redirect_uris' => $adresy,
        'grant_types' => ['authorization_code', 'refresh_token'],
        'response_types' => ['code'],
        'token_endpoint_auth_method' => 'none',
    ];
}

// --- zgoda ------------------------------------------------------------------

function sprawdz_wniosek(array $konf, array $q): array {
    $id = (string) ($q['client_id'] ?? '');
    $w = baza($konf)->prepare('SELECT * FROM klienci WHERE client_id = ?');
    $w->execute([$id]);
    $klient = $w->fetch();
    if (!$klient) throw new InvalidArgumentException('Nie znam tego klienta.');

    $powrot = (string) ($q['redirect_uri'] ?? '');
    $dozwolone = json_decode($klient['adresy_powrotu'], true) ?: [];
    // Porównanie dokładne - dopasowanie po przedrostku to klasyczna dziura.
    if (!in_array($powrot, $dozwolone, true)) {
        throw new InvalidArgumentException('Adres powrotu nie zgadza się z tym, co klient zarejestrował.');
    }
    if (($q['code_challenge_method'] ?? '') !== 'S256' || ($q['code_challenge'] ?? '') === '') {
        throw new InvalidArgumentException('Wymagam PKCE z metodą S256.');
    }
    return ['klient' => $klient, 'powrot' => $powrot,
            'wyzwanie' => (string) $q['code_challenge'],
            'stan' => (string) ($q['state'] ?? '')];
}

function wydaj_kod(array $konf, array $wniosek, string $tozsamosc): string {
    $kod = losowy(32);
    $w = baza($konf)->prepare('INSERT INTO kody
        (skrot, client_id, adres_powrotu, wyzwanie, tozsamosc, wygasa) VALUES (?,?,?,?,?,?)');
    $w->execute([skrot($kod), $wniosek['klient']['client_id'], $wniosek['powrot'],
                 $wniosek['wyzwanie'], $tozsamosc, time() + 300]);
    return $kod;
}

// --- wymiana na żetony ------------------------------------------------------

function wydaj_zetony(array $konf, string $clientId, string $tozsamosc): array {
    $pdo = baza($konf);
    $dostep = losowy(32);
    $odswiezenie = losowy(32);
    $w = $pdo->prepare('INSERT INTO zetony (skrot, rodzaj, client_id, tozsamosc, wygasa) VALUES (?,?,?,?,?)');
    $w->execute([skrot($dostep), 'dostep', $clientId, $tozsamosc, time() + 3600]);
    $w->execute([skrot($odswiezenie), 'odswiezenie', $clientId, $tozsamosc, time() + 2592000]);
    return ['access_token' => $dostep, 'token_type' => 'Bearer', 'expires_in' => 3600,
            'refresh_token' => $odswiezenie];
}

function wymien(array $konf, array $post): array {
    $pdo = baza($konf);
    $clientId = (string) ($post['client_id'] ?? '');

    if (($post['grant_type'] ?? '') === 'authorization_code') {
        $w = $pdo->prepare('SELECT * FROM kody WHERE skrot = ? AND wygasa > ?');
        $w->execute([skrot((string) ($post['code'] ?? '')), time()]);
        $kod = $w->fetch();
        if (!$kod) throw new InvalidArgumentException('Kod nieznany albo przeterminowany.');
        // Kod jest jednorazowy niezależnie od tego, czy wymiana się uda.
        $pdo->prepare('DELETE FROM kody WHERE skrot = ?')->execute([$kod['skrot']]);

        if (!hash_equals($kod['client_id'], $clientId)) {
            throw new InvalidArgumentException('Kod należy do innego klienta.');
        }
        if (!hash_equals($kod['adres_powrotu'], (string) ($post['redirect_uri'] ?? ''))) {
            throw new InvalidArgumentException('Adres powrotu się nie zgadza.');
        }
        $weryfikator = (string) ($post['code_verifier'] ?? '');
        $wyliczone = rtrim(strtr(base64_encode(hash('sha256', $weryfikator, true)), '+/', '-_'), '=');
        if (!hash_equals($kod['wyzwanie'], $wyliczone)) {
            throw new InvalidArgumentException('PKCE się nie zgadza.');
        }
        return wydaj_zetony($konf, $clientId, $kod['tozsamosc']);
    }

    if (($post['grant_type'] ?? '') === 'refresh_token') {
        $stary = skrot((string) ($post['refresh_token'] ?? ''));
        $w = $pdo->prepare('SELECT * FROM zetony WHERE skrot = ? AND rodzaj = ? AND wygasa > ?');
        $w->execute([$stary, 'odswiezenie', time()]);
        $z = $w->fetch();
        if (!$z) throw new InvalidArgumentException('Żeton odświeżenia nieznany albo przeterminowany.');
        if (!hash_equals($z['client_id'], $clientId)) {
            throw new InvalidArgumentException('Żeton należy do innego klienta.');
        }
        // Rotacja: stary ginie przy wydaniu nowego.
        $pdo->prepare('DELETE FROM zetony WHERE skrot = ?')->execute([$stary]);
        return wydaj_zetony($konf, $clientId, $z['tozsamosc']);
    }

    throw new InvalidArgumentException('Nieobsługiwany grant_type.');
}
